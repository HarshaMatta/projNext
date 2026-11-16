BEGIN;
-- The verified backend JWT subject is the provider-owned auth.users UUID.
CREATE TABLE next_private.account_identities (
  user_id uuid PRIMARY KEY REFERENCES next_private.accounts(user_id),
  issuer next_private.external_id NOT NULL
);
ALTER TABLE next_private.account_identities ENABLE ROW LEVEL SECURITY;
ALTER TABLE next_private.account_identities FORCE ROW LEVEL SECURITY;
CREATE POLICY own_account_identity ON next_private.account_identities TO next_gateway
  USING (user_id = next_private.current_subject())
  WITH CHECK (user_id = next_private.current_subject());
GRANT SELECT, INSERT ON next_private.account_identities TO next_gateway;
COMMIT;
