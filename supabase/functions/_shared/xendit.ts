// Calls to Xendit's Payment Sessions API (https://docs.xendit.co).
// The secret key is read from Supabase secrets and never reaches the app.

const XENDIT_API = 'https://api.xendit.co';

export type XenditSession = {
  payment_session_id: string;
  reference_id: string;
  status: 'ACTIVE' | 'COMPLETED' | 'EXPIRED' | 'CANCELED';
  amount: number;
  currency: string;
  payment_link_url: string;
  expires_at: string;
  payment_id?: string | null;
};

export class XenditError extends Error {
  constructor(
    message: string,
    readonly status: number,
    readonly code?: string,
  ) {
    super(message);
  }
}

function secretKey(): string {
  const key = Deno.env.get('XENDIT_SECRET_KEY');
  if (!key) throw new XenditError('XENDIT_SECRET_KEY is not set.', 500);
  return key;
}

async function call(path: string, init: RequestInit = {}): Promise<unknown> {
  const response = await fetch(`${XENDIT_API}${path}`, {
    ...init,
    headers: {
      // Basic auth: the secret key is the username, the password is empty.
      Authorization: `Basic ${btoa(`${secretKey()}:`)}`,
      'Content-Type': 'application/json',
      ...init.headers,
    },
  });
  const text = await response.text();
  let body: Record<string, unknown> = {};
  try {
    body = text ? JSON.parse(text) : {};
  } catch {
    // Not JSON: keep the raw text in the error below.
  }
  if (!response.ok) {
    throw new XenditError(
      String(body.message ?? text ?? 'Xendit request failed.'),
      response.status,
      typeof body.error_code === 'string' ? body.error_code : undefined,
    );
  }
  return body;
}

export function createSession(body: Record<string, unknown>): Promise<XenditSession> {
  return call('/sessions', {
    method: 'POST',
    body: JSON.stringify(body),
  }) as Promise<XenditSession>;
}

export function getSession(sessionId: string): Promise<XenditSession> {
  return call(`/sessions/${encodeURIComponent(sessionId)}`) as Promise<XenditSession>;
}

export function cancelSession(sessionId: string): Promise<XenditSession> {
  return call(`/sessions/${encodeURIComponent(sessionId)}/cancel`, {
    method: 'POST',
  }) as Promise<XenditSession>;
}

/** Compares two secrets without leaking their length or content by timing. */
export function sameSecret(a: string, b: string): boolean {
  const encoder = new TextEncoder();
  const left = encoder.encode(a);
  const right = encoder.encode(b);
  let difference = left.length ^ right.length;
  for (let i = 0; i < Math.max(left.length, right.length); i++) {
    difference |= (left[i] ?? 0) ^ (right[i] ?? 0);
  }
  return difference === 0;
}
