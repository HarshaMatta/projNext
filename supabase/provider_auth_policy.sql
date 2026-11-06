-- Approved Provider Policy Setup for Supabase Auth auth.sessions
-- Grants row-locking capability to next_auth_reader under default-deny RLS
-- without permitting data modification.

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'auth' AND tablename = 'sessions' AND policyname = 'next_auth_session_reader'
  ) THEN
    CREATE POLICY next_auth_session_reader ON auth.sessions
      FOR SELECT TO next_auth_reader
      USING (true);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'auth' AND tablename = 'sessions' AND policyname = 'next_auth_session_locker'
  ) THEN
    CREATE POLICY next_auth_session_locker ON auth.sessions
      FOR UPDATE TO next_auth_reader
      USING (true)
      WITH CHECK (false);
  END IF;
END $$;
