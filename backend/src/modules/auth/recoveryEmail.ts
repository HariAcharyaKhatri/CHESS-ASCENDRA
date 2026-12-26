/** Transactional email is opt-in; no provider secret is ever sent to a client. */
export function createRecoveryEmailSender(
  apiKey: string | undefined,
  from: string | undefined,
  transport: typeof fetch = fetch,
): ((email: string, token: string) => Promise<void>) | undefined {
  const key = apiKey?.trim();
  const sender = from?.trim();
  if (!key || !sender) return undefined;
  return async (email, token) => {
    const response = await transport('https://api.resend.com/emails', {
      method: 'POST',
      headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        from: sender, to: [email], subject: 'Chess Ascendra password recovery',
        text: `Your one-time password recovery token is:\n\n${token}\n\nEnter it in Chess Ascendra's password recovery screen. It expires in 30 minutes. If you did not request this, ignore this email.`,
      }),
      signal: AbortSignal.timeout(10000),
    });
    if (!response.ok) throw new Error('Password recovery provider rejected delivery');
  };
}
