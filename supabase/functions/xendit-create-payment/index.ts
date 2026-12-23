// Starts paying an order with Xendit.
//
// The signed-in customer sends { order_id, method }. This function:
//   1. calls start_payment() as the customer, which checks the order is theirs,
//      still 'pending_payment', unexpired and its menu open, and saves a
//      'pending' payments row for the order total;
//   2. cancels any earlier unpaid Xendit session for the same order, so only
//      the newest link can be paid;
//   3. creates a Xendit Payment Session (hosted payment page) for the payment,
//      expiring with the order's payment deadline;
//   4. returns the payment page link for the app to open.
//
// Payment is only confirmed by the xendit-callback function.
//
// Secrets: XENDIT_SECRET_KEY (test key in test mode).
// Optional: XENDIT_SUCCESS_URL, XENDIT_CANCEL_URL (HTTPS pages to return to).
import { createClient } from 'npm:@supabase/supabase-js@2';
import { cancelSession, createSession, XenditError, type XenditSession } from '../_shared/xendit.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

type Method = 'online_banking' | 'card' | 'ewallet';

// Xendit channel codes (Malaysia, MYR) shown for each method in the app.
// Check them against Payment Settings in the Xendit dashboard: a channel
// that isn't enabled there is rejected, and the session is then created with
// every enabled channel instead (see createWithFallback).
const CHANNELS: Record<Method, string[]> = {
  online_banking: [
    'AFFIN_FPX', 'AGRO_FPX', 'ALLIANCE_FPX', 'AMBANK_FPX', 'BOC_FPX', 'BSN_FPX',
    'CIMB_FPX', 'HLB_FPX', 'HSBC_FPX', 'ISLAM_FPX', 'KFH_FPX', 'MAYB2U_FPX',
    'MUAMALAT_FPX', 'OCBC_FPX', 'PUBLIC_FPX', 'RAKYAT_FPX', 'RHB_FPX',
    'SCH_FPX', 'UOB_FPX',
  ],
  card: ['CARDS'],
  ewallet: ['TOUCHNGO', 'GRABPAY', 'SHOPEEPAY'],
};

function reply(body: Record<string, unknown>, status = 200): Response {
  return Response.json(body, { status, headers: corsHeaders });
}

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }
  if (request.method !== 'POST') {
    return reply({ error: 'Method not allowed.' }, 405);
  }

  const authorization = request.headers.get('Authorization');
  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !anonKey || !serviceKey || !Deno.env.get('XENDIT_SECRET_KEY')) {
    return reply({ error: 'Payment service is not configured.' }, 500);
  }
  if (!authorization) {
    return reply({ error: 'Authentication required.' }, 401);
  }

  // Acts as the customer: row-level security and start_payment() checks apply.
  const customer = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const accessToken = authorization.replace(/^Bearer\s+/i, '');
  const { data: authData, error: authError } = await customer.auth.getUser(accessToken);
  if (authError || !authData.user) {
    return reply({ error: 'Authentication required.' }, 401);
  }

  let body: { order_id?: unknown; method?: unknown };
  try {
    body = await request.json();
  } catch {
    return reply({ error: 'Invalid request body.' }, 400);
  }
  const orderId = body.order_id;
  const method = body.method;
  if (typeof orderId !== 'string' || !orderId) {
    return reply({ error: 'Order ID is required.' }, 400);
  }
  if (typeof method !== 'string' || !(method in CHANNELS)) {
    return reply({ error: 'Choose a payment method.' }, 400);
  }

  // 1. Save a pending payment (the database checks the order can be paid).
  const { data: payment, error: startError } = await customer.rpc('start_payment', {
    p_order_id: orderId,
    p_method: method,
  });
  if (startError || !payment) {
    // Messages raised by start_payment() are written for customers.
    const known = ['P0002', '22023'].includes(startError?.code ?? '');
    console.error('start_payment failed', startError);
    return reply(
      { error: known ? startError!.message : 'Could not start the payment. Please try again.' },
      known ? 400 : 500,
    );
  }

  // Server-only writes (provider details, failed attempts) use the service role.
  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  const { data: order, error: orderError } = await admin
    .from('orders')
    .select('id, order_number, payment_expires_at')
    .eq('id', orderId)
    .single();
  if (orderError || !order) {
    console.error('order lookup failed', orderError);
    await failPayment(admin, payment.id, 'Order lookup failed.');
    return reply({ error: 'Could not start the payment. Please try again.' }, 500);
  }

  // 2. Only the newest payment link for an order can be paid.
  await cancelEarlierSessions(admin, orderId, payment.id);

  // 3. Create the hosted payment page.
  const successUrl = Deno.env.get('XENDIT_SUCCESS_URL');
  const cancelUrl = Deno.env.get('XENDIT_CANCEL_URL');
  const session: Record<string, unknown> = {
    reference_id: payment.id,
    session_type: 'PAY',
    mode: 'PAYMENT_LINK',
    amount: Number(payment.amount),
    currency: 'MYR',
    country: 'MY',
    locale: 'en',
    capture_method: 'AUTOMATIC',
    description: `What2Eat order ${order.order_number}`,
    expires_at: new Date(order.payment_expires_at).toISOString(),
    allowed_payment_channels: CHANNELS[method as Method],
    metadata: { order_id: order.id, order_number: order.order_number },
    ...(successUrl ? { success_return_url: successUrl } : {}),
    ...(cancelUrl ? { cancel_return_url: cancelUrl } : {}),
  };

  let created: XenditSession;
  try {
    created = await createWithFallback(session);
  } catch (error) {
    console.error('Xendit session failed', error);
    await failPayment(
      admin,
      payment.id,
      error instanceof Error ? error.message.slice(0, 500) : 'Xendit request failed.',
    );
    return reply({ error: 'Could not open the payment page. Please try again.' }, 502);
  }

  const { error: saveError } = await admin
    .from('payments')
    .update({ provider: 'xendit', provider_reference: created.payment_session_id })
    .eq('id', payment.id);
  if (saveError) {
    // The callback can't match an unsaved session: don't let it be paid.
    console.error('saving session failed', saveError);
    await cancelSession(created.payment_session_id).catch(() => {});
    await failPayment(admin, payment.id, 'Could not save the payment session.');
    return reply({ error: 'Could not start the payment. Please try again.' }, 500);
  }

  // 4. The app opens this link.
  return reply({
    payment_id: payment.id,
    payment_session_id: created.payment_session_id,
    payment_link_url: created.payment_link_url,
    expires_at: created.expires_at,
  });
});

/**
 * Creates the session. If Xendit rejects the request (400, e.g. a channel
 * that isn't enabled on the account, or an expiry it doesn't accept), tries
 * once more without the channel list and expiry, so the customer can still
 * pay. A late payment is still handled: complete_payment() confirms it while
 * the menu is open, or gives a voucher instead.
 */
async function createWithFallback(session: Record<string, unknown>): Promise<XenditSession> {
  try {
    return await createSession(session);
  } catch (error) {
    if (!(error instanceof XenditError) || error.status !== 400) throw error;
    console.warn('Xendit rejected the session, retrying without channels/expiry:', error.code, error.message);
    const { allowed_payment_channels: _channels, expires_at: _expiry, ...rest } = session;
    return await createSession(rest);
  }
}

/** Marks a payment attempt failed through complete_payment() (service role). */
async function failPayment(
  admin: ReturnType<typeof createClient>,
  paymentId: string,
  reason: string,
): Promise<void> {
  const { error } = await admin.rpc('complete_payment', {
    p_payment_id: paymentId,
    p_succeeded: false,
    p_provider: 'xendit',
    p_provider_reference: null,
    p_failure_reason: reason,
  });
  if (error) console.error('complete_payment (failed) failed', error);
}

/** Cancels the order's other unpaid Xendit sessions and fails their payments. */
async function cancelEarlierSessions(
  admin: ReturnType<typeof createClient>,
  orderId: string,
  currentPaymentId: string,
): Promise<void> {
  const { data: earlier, error } = await admin
    .from('payments')
    .select('id, provider_reference')
    .eq('order_id', orderId)
    .eq('status', 'pending')
    .neq('id', currentPaymentId);
  if (error) {
    console.error('earlier payments lookup failed', error);
    return;
  }
  for (const old of earlier ?? []) {
    if (old.provider_reference) {
      try {
        await cancelSession(old.provider_reference);
      } catch (cancelError) {
        // Not cancelled (e.g. 422: already paid or expired): leave the payment
        // pending so the callback records what really happened.
        console.warn('cancel session failed', old.provider_reference, cancelError);
        continue;
      }
    }
    const { error: failError } = await admin.rpc('complete_payment', {
      p_payment_id: old.id,
      p_succeeded: false,
      p_provider: 'xendit',
      p_provider_reference: old.provider_reference,
      p_failure_reason: 'Replaced by a new payment attempt.',
    });
    if (failError) console.error('failing earlier payment failed', failError);
  }
}
