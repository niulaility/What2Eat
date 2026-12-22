// Xendit webhook for Payment Sessions: payment_session.completed and
// payment_session.expired. Deploy with --no-verify-jwt (Xendit sends no
// Supabase token).
//
// Checks:
//   - the x-callback-token header equals XENDIT_CALLBACK_TOKEN (the webhook
//     verification token in the Xendit dashboard);
//   - the session is read again from Xendit, so the payload itself is never
//     trusted to confirm a payment;
//   - the session belongs to the payment it names, and the amount matches.
// Then complete_payment() records the result: a paid order becomes
// 'confirmed' (or is refunded if the menu has closed or it was cancelled).
//
// Repeated callbacks are safe: complete_payment() ignores payments that are
// no longer pending.
//
// Secrets: XENDIT_SECRET_KEY, XENDIT_CALLBACK_TOKEN.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { getSession, sameSecret, XenditError } from '../_shared/xendit.ts';

const HANDLED_EVENTS = ['payment_session.completed', 'payment_session.expired'];

function reply(body: Record<string, unknown>, status = 200): Response {
  return Response.json(body, { status });
}

Deno.serve(async (request: Request) => {
  if (request.method !== 'POST') {
    return reply({ error: 'Method not allowed.' }, 405);
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const callbackToken = Deno.env.get('XENDIT_CALLBACK_TOKEN');
  if (!supabaseUrl || !serviceKey || !callbackToken || !Deno.env.get('XENDIT_SECRET_KEY')) {
    console.error('xendit-callback is not configured');
    return reply({ error: 'Not configured.' }, 500);
  }

  const token = request.headers.get('x-callback-token') ?? '';
  if (!sameSecret(token, callbackToken)) {
    return reply({ error: 'Invalid callback token.' }, 401);
  }

  let payload: { event?: unknown; data?: { payment_session_id?: unknown } };
  try {
    payload = await request.json();
  } catch {
    return reply({ error: 'Invalid body.' }, 400);
  }
  const event = typeof payload.event === 'string' ? payload.event : '';
  const sessionId = payload.data?.payment_session_id;
  if (!HANDLED_EVENTS.includes(event) || typeof sessionId !== 'string') {
    // Other events: acknowledge so Xendit doesn't retry.
    return reply({ ignored: true });
  }

  // The session as Xendit has it now, not as the payload claims.
  let session;
  try {
    session = await getSession(sessionId);
  } catch (error) {
    if (error instanceof XenditError && error.status === 404) {
      console.warn('unknown session', sessionId);
      return reply({ ignored: true });
    }
    console.error('get session failed', error);
    return reply({ error: 'Could not verify the session.' }, 500); // Xendit retries
  }

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  // reference_id is our payments.id (see xendit-create-payment).
  const { data: payment, error: paymentError } = await admin
    .from('payments')
    .select('id, order_id, amount, status, provider_reference')
    .eq('id', session.reference_id)
    .maybeSingle();
  if (paymentError) {
    console.error('payment lookup failed', paymentError);
    return reply({ error: 'Lookup failed.' }, 500);
  }
  if (!payment || payment.provider_reference !== session.payment_session_id) {
    console.warn('session does not match a payment', sessionId, session.reference_id);
    return reply({ ignored: true });
  }

  if (payment.status !== 'pending') {
    if (payment.status === 'failed' && session.status === 'COMPLETED') {
      // Paid on a link we had given up on: needs an admin refund or fix.
      console.error('PAID SESSION ON A FAILED PAYMENT, needs admin follow-up', {
        payment_id: payment.id,
        order_id: payment.order_id,
        session_id: sessionId,
      });
    }
    return reply({ already_processed: true });
  }

  let succeeded: boolean;
  let reason: string | null = null;
  if (session.status === 'COMPLETED') {
    const amountMatches = Math.abs(Number(session.amount) - Number(payment.amount)) < 0.005 &&
      session.currency === 'MYR';
    if (!amountMatches) {
      // Left pending for an admin to check; never confirm a wrong amount.
      console.error('PAID AMOUNT DOES NOT MATCH, needs admin follow-up', {
        payment_id: payment.id,
        expected: payment.amount,
        paid: session.amount,
        currency: session.currency,
      });
      return reply({ mismatch: true });
    }
    succeeded = true;
  } else if (session.status === 'EXPIRED' || session.status === 'CANCELED') {
    succeeded = false;
    reason = session.status === 'EXPIRED' ? 'Payment session expired.' : 'Payment session cancelled.';
  } else {
    // Still ACTIVE: nothing to record yet.
    return reply({ ignored: true });
  }

  const { error: completeError } = await admin.rpc('complete_payment', {
    p_payment_id: payment.id,
    p_succeeded: succeeded,
    p_provider: 'xendit',
    p_provider_reference: session.payment_session_id,
    p_failure_reason: reason,
  });
  if (completeError) {
    console.error('complete_payment failed', completeError);
    return reply({ error: 'Could not record the payment.' }, 500); // Xendit retries
  }

  return reply({ ok: true });
});
