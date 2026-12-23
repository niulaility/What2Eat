// Xendit webhook for Payouts v2 (dashboard: Settings > Webhooks > "Payout").
// Deploy with --no-verify-jwt (Xendit sends no Supabase token).
//
// Checks:
//   - the x-callback-token header equals XENDIT_CALLBACK_TOKEN (the webhook
//     verification token in the Xendit dashboard);
//   - the payout is read again from Xendit, so the payload itself is never
//     trusted;
//   - Xendit's reference_id is one of our payouts.
// Then record_payout_result() saves it: SUCCEEDED completes the payout (the
// vendor is notified), FAILED / CANCELLED / REVERSED fail it.
//
// Repeated callbacks are safe: the same status is simply saved again.
//
// Secrets: XENDIT_SECRET_KEY, XENDIT_CALLBACK_TOKEN.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { getPayout, sameSecret, XenditError } from '../_shared/xendit.ts';

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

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
    console.error('xendit-payout-callback is not configured');
    return reply({ error: 'Not configured.' }, 500);
  }

  const token = request.headers.get('x-callback-token') ?? '';
  if (!sameSecret(token, callbackToken)) {
    return reply({ error: 'Invalid callback token.' }, 401);
  }

  let payload: Record<string, unknown>;
  try {
    payload = await request.json();
  } catch {
    return reply({ error: 'Invalid body.' }, 400);
  }
  // The payout may be the body itself or wrapped in "data".
  const body = (
    payload.data && typeof payload.data === 'object' ? payload.data : payload
  ) as Record<string, unknown>;
  const xenditId = body.id;
  if (typeof xenditId !== 'string' || xenditId.length === 0) {
    // Not a payout event (e.g. the dashboard's test): acknowledge it.
    return reply({ ignored: true });
  }

  // The payout as Xendit has it now, not as the payload claims.
  let payout;
  try {
    payout = await getPayout(xenditId);
  } catch (error) {
    if (error instanceof XenditError && error.status === 404) {
      return reply({ ignored: true });
    }
    console.error('getPayout failed', xenditId, error);
    // 500 makes Xendit retry later.
    return reply({ error: 'Could not verify payout.' }, 500);
  }

  if (!UUID.test(payout.reference_id ?? '')) {
    // Not one of ours (e.g. a payout made by hand in the dashboard).
    return reply({ ignored: true });
  }

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false },
  });
  const { error } = await admin.rpc('record_payout_result', {
    p_payout_id: payout.reference_id,
    p_reference: payout.id,
    p_provider_status: payout.status,
    p_failure: payout.failure_code ?? null,
  });
  if (error) {
    if (error.code === 'P0002' || error.code === '22023') {
      console.error('Payout callback does not match', payout.reference_id, error.message);
      return reply({ ignored: true });
    }
    console.error('record_payout_result failed', payout.reference_id, error);
    return reply({ error: 'Could not save payout.' }, 500);
  }

  return reply({ ok: true });
});
