-- Allow Muse as a verified provider on pending consent rows.
ALTER TABLE next_private.oauth_consents
  DROP CONSTRAINT IF EXISTS oauth_consents_provider_check;

ALTER TABLE next_private.oauth_consents
  ADD CONSTRAINT oauth_consents_provider_check
  CHECK (provider IN ('chatgpt', 'gemini', 'muse'));
COMMIT;
