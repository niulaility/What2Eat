// Warns a vendor by email.
//
// An admin sends either:
//   { vendor_id, reason }  to issue a new warning, or
//   { warning_id }         to resend one whose email didn't go out.
// The warning is saved by issue_vendor_warning() (which checks the caller is
// an admin), emailed to the vendor through Resend, then marked as emailed.
//
// Secrets: RESEND_API_KEY, RESEND_FROM_EMAIL.
import { createClient } from 'npm:@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function reply(body: Record<string, unknown>, status = 200): Response {
  return Response.json(body, { status, headers: corsHeaders });
}

function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, (character) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  })[character] ?? character);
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
  const resendApiKey = Deno.env.get('RESEND_API_KEY');
  const sender = Deno.env.get('RESEND_FROM_EMAIL');
  if (!supabaseUrl || !anonKey || !serviceKey || !resendApiKey || !sender) {
    return reply({ error: 'Email service is not configured.' }, 500);
  }
  if (!authorization) {
    return reply({ error: 'Authentication required.' }, 401);
  }

  // Acts as the admin: issue_vendor_warning() and row-level security apply.
  const admin = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const accessToken = authorization.replace(/^Bearer\s+/i, '');
  const { data: authData, error: authError } = await admin.auth.getUser(accessToken);
  if (authError || !authData.user) {
    return reply({ error: 'Authentication required.' }, 401);
  }

  const { data: caller } = await admin
    .from('profiles')
    .select('role')
    .eq('id', authData.user.id)
    .single();
  if (caller?.role !== 'admin') {
    return reply({ error: 'Only administrators can warn vendors.' }, 403);
  }

  let body: { vendor_id?: unknown; reason?: unknown; warning_id?: unknown };
  try {
    body = await request.json();
  } catch {
    return reply({ error: 'Invalid request body.' }, 400);
  }

  // 1. A new warning, or an earlier one to resend.
  let warningId: string;
  if (typeof body.warning_id === 'string') {
    warningId = body.warning_id;
  } else if (typeof body.vendor_id === 'string' && typeof body.reason === 'string') {
    const { data, error } = await admin.rpc('issue_vendor_warning', {
      p_vendor_id: body.vendor_id,
      p_reason: body.reason,
    });
    if (error || typeof data !== 'string') {
      // Messages raised by issue_vendor_warning() are written for admins.
      const known = ['P0002', '22023', '42501'].includes(error?.code ?? '');
      console.error('issue_vendor_warning failed', error);
      return reply(
        { error: known ? error!.message : 'Could not save the warning. Please try again.' },
        known ? 400 : 500,
      );
    }
    warningId = data;
  } else {
    return reply({ error: 'A vendor and a reason are required.' }, 400);
  }

  const { data: warning, error: warningError } = await admin
    .from('vendor_warnings')
    .select('id, vendor_id, reason, email_sent_at, created_at, vendors(user_id, business_name)')
    .eq('id', warningId)
    .single();
  if (warningError || !warning) {
    return reply({ error: 'Warning not found.' }, 404);
  }
  if (warning.email_sent_at) {
    return reply({ warning_id: warning.id, sent: true, already_sent: true });
  }

  const vendor = Array.isArray(warning.vendors) ? warning.vendors[0] : warning.vendors;
  const { data: vendorProfile } = await admin
    .from('profiles')
    .select('email, full_name')
    .eq('id', vendor?.user_id ?? '')
    .single();
  if (!vendor || !vendorProfile?.email) {
    return reply({ warning_id: warning.id, error: 'Vendor email address was not found.' }, 404);
  }

  // 2. Email the vendor. The idempotency key stops a retry sending it twice.
  const name = escapeHtml(vendorProfile.full_name || 'there');
  const business = escapeHtml(vendor.business_name);
  const reason = escapeHtml(warning.reason).replace(/\n/g, '<br>');
  const resendResponse = await fetch('https://api.resend.com/emails', {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${resendApiKey}`,
      'Content-Type': 'application/json',
      'Idempotency-Key': `vendor-warning-${warning.id}`,
    },
    body: JSON.stringify({
      from: sender,
      to: [vendorProfile.email],
      subject: 'A warning about your What2Eat vendor account',
      html: `<div style="font-family:Arial,sans-serif;color:#253729;line-height:1.6;max-width:600px;margin:auto"><h1 style="font-size:24px">Account warning</h1><p>Hello ${name},</p><p>The What2Eat team has issued a warning for <strong>${business}</strong>.</p><p><strong>Reason:</strong><br>${reason}</p><p>Please take steps to address this. Repeated or serious issues may lead to your vendor account being suspended.</p><p>Thank you,<br>The What2Eat team</p></div>`,
    }),
  });
  if (!resendResponse.ok) {
    console.error('Resend rejected vendor warning email with status:', resendResponse.status);
    return reply(
      { warning_id: warning.id, error: 'The warning was saved, but the email could not be sent.' },
      502,
    );
  }

  // 3. Mark it emailed (clients can't update warnings, so the service role does).
  const service = createClient(supabaseUrl, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { error: markError } = await service
    .from('vendor_warnings')
    .update({ email_sent_at: new Date().toISOString() })
    .eq('id', warning.id);
  if (markError) console.error('marking warning emailed failed', markError);

  return reply({ warning_id: warning.id, sent: true });
});
