import { createClient } from 'npm:@supabase/supabase-js@2';

// Signs in with a username instead of an email address without revealing
// the email: the lookup happens on the server and only a session is
// returned. Unknown usernames and wrong passwords give the same answer.

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function json(body: Record<string, unknown>, status = 200): Response {
  return Response.json(body, { status, headers: corsHeaders });
}

const invalidCredentials = 'Invalid username or password.';

Deno.serve(async (request: Request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (request.method !== 'POST') return json({ error: 'Method not allowed.' }, 405);

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  if (!supabaseUrl || !serviceRoleKey || !anonKey) {
    console.error('Username sign-in is missing Supabase server secrets.');
    return json({ error: 'Sign-in is not configured.' }, 500);
  }

  let body: Record<string, unknown>;
  try {
    body = await request.json();
  } catch {
    return json({ error: 'Invalid request body.' }, 400);
  }
  const username = typeof body.username === 'string' ? body.username.trim() : '';
  const password = typeof body.password === 'string' ? body.password : '';
  if (!username || !password || username.length > 30 || password.length > 128) {
    return json({ error: invalidCredentials }, 400);
  }

  const server = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: profile, error: lookupError } = await server
    .from('profiles')
    .select('email')
    // Exact match, like the previous username lookup.
    .eq('username', username)
    .maybeSingle();
  if (lookupError) {
    console.error('Username lookup failed:', lookupError.code);
    return json({ error: 'Could not sign in. Please try again.' }, 500);
  }
  if (!profile?.email) return json({ error: invalidCredentials }, 400);

  // Password check through Supabase Auth, so its rules and the sign-in hook
  // (suspended accounts) still apply.
  const auth = createClient(supabaseUrl, anonKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data, error } = await auth.auth.signInWithPassword({
    email: profile.email,
    password,
  });
  if (error || !data.session) {
    const message = error?.message ?? '';
    // Messages from the sign-in hook (suspension) are meant for the user.
    if (/suspended/i.test(message)) return json({ error: message }, 403);
    if (/not confirmed/i.test(message)) {
      return json({ error: 'Confirm your email address before signing in.' }, 400);
    }
    return json({ error: invalidCredentials }, 400);
  }

  return json({ refresh_token: data.session.refresh_token });
});
