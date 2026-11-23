-- Existing consent rows were created exclusively by the ChatGPT flow.
ALTER TABLE next_private.oauth_consents
  ADD COLUMN provider text NOT NULL DEFAULT 'chatgpt'
  CHECK (provider IN ('chatgpt', 'gemini'));
COMMIT;
