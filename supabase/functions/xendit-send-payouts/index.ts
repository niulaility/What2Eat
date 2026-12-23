// Sends due vendor payouts to Xendit (Payouts v2). A scheduled job calls this
// every 5 minutes (migration 054). Deploy with --no-verify-jwt: it takes no
// input and only sends payouts that are already due, so calling it more often
// does no harm.
//
// For each payout that claim_payouts_to_send() hands over:
//   - POST /v2/payouts to the vendor's bank, using the payout id as both the
//     reference_id and the Idempotency-key, so a retry never pays twice;
//   - Xendit accepted it: save Xendit's payout id and status;
//   - Xendit refused it (4xx): mark the payout failed with Xendit's message;
//   - Xendit could not be reached (5xx, network): release it for the next run.
// xendit-payout-callback later marks the payout completed or failed.
//
// Secrets: XENDIT_SECRET_KEY (needs the Money-out permission).
import { createClient } from 'npm:@supabase/supabase-js@2';
import { createPayout, XenditError } from '../_shared/xendit.ts';

type DuePayout = {
  id: string;
  net_amount: number | string;
  bank_code: string;
  account_holder_name: string;
  account_number: string;
};

function reply(body: Record<string, unknown>, status = 200): Response {
  return Response.json(body, { status });
}

Deno.serve(async (request: Request) => {
  if (request.method !== 'POST') {
    return reply({ error: 'Method not allowed.' }, 405);
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceKey || !Deno.env.get('XENDIT_SECRET_KEY')) {
    console.error('xendit-send-payouts is not configured');
    return reply({ error: 'Not configured.' }, 500);
  }
  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false },
  });

  const { data: due, error: claimError } = await admin.rpc('claim_payouts_to_send', {
    p_limit: 20,
  });
  if (claimError) {
    console.error('claim_payouts_to_send failed', claimError);
    return reply({ error: 'Could not load payouts.' }, 500);
  }

  let sent = 0;
  let failed = 0;
  let retry = 0;
  for (const payout of (due ?? []) as DuePayout[]) {
    try {
      const result = await createPayout(
        {
          reference_id: payout.id,
          channel_code: payout.bank_code,
          channel_properties: {
            account_holder_name: payout.account_holder_name,
            account_number: payout.account_number,
          },
          amount: Number(payout.net_amount),
          currency: 'MYR',
          description: 'What2Eat menu payout',
        },
        payout.id,
      );
      const { error } = await admin.rpc('record_payout_result', {
        p_payout_id: payout.id,
        p_reference: result.id,
        p_provider_status: result.status,
        p_failure: result.failure_code ?? null,
      });
      if (error) console.error('record_payout_result failed', payout.id, error);
      sent++;
    } catch (error) {
      if (error instanceof XenditError && error.status >= 400 && error.status < 500) {
        // Refused (e.g. invalid account, insufficient balance): needs a person.
        console.error('Xendit refused payout', payout.id, error.status, error.code, error.message);
        const { error: recordError } = await admin.rpc('record_payout_result', {
          p_payout_id: payout.id,
          p_reference: null,
          p_provider_status: 'FAILED',
          p_failure: [error.code, error.message].filter(Boolean).join(': '),
        });
        if (recordError) console.error('record_payout_result failed', payout.id, recordError);
        failed++;
      } else {
        console.error('Xendit unreachable for payout', payout.id, error);
        const { error: releaseError } = await admin.rpc('release_payout', {
          p_payout_id: payout.id,
        });
        if (releaseError) console.error('release_payout failed', payout.id, releaseError);
        retry++;
      }
    }
  }

  return reply({ sent, failed, retry });
});
