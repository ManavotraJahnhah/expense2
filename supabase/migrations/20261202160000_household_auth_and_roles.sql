CREATE TABLE IF NOT EXISTS household_members (
  household_id uuid NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role text NOT NULL CHECK (role IN ('admin', 'member')),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (household_id, user_id)
);

CREATE TABLE IF NOT EXISTS household_access_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  household_id uuid NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'denied')),
  requested_at timestamptz NOT NULL DEFAULT now(),
  responded_at timestamptz,
  UNIQUE (household_id, user_id)
);

CREATE TABLE IF NOT EXISTS household_admin_bootstrap (
  household_id uuid NOT NULL REFERENCES households(id) ON DELETE CASCADE,
  email text NOT NULL,
  PRIMARY KEY (household_id, email)
);

ALTER TABLE household_backups
  ADD COLUMN IF NOT EXISTS is_trusted_snapshot boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL;

INSERT INTO household_admin_bootstrap (household_id, email)
SELECT '7fdd2d9f-4a4a-4b6b-a192-1610e7558ff0'::uuid, 'jahnhahcraven@gmail.com'
WHERE EXISTS (
  SELECT 1 FROM households
  WHERE id = '7fdd2d9f-4a4a-4b6b-a192-1610e7558ff0'::uuid
)
ON CONFLICT DO NOTHING;

CREATE INDEX IF NOT EXISTS household_access_requests_pending_idx
  ON household_access_requests (household_id, requested_at)
  WHERE status = 'pending';

CREATE OR REPLACE FUNCTION is_household_member(p_household_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT auth.uid() IS NOT NULL AND EXISTS (
    SELECT 1
    FROM household_members hm
    WHERE hm.household_id = p_household_id
      AND hm.user_id = auth.uid()
  );
$$;

CREATE OR REPLACE FUNCTION is_household_admin(p_household_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT auth.uid() IS NOT NULL AND EXISTS (
    SELECT 1
    FROM household_members hm
    WHERE hm.household_id = p_household_id
      AND hm.user_id = auth.uid()
      AND hm.role = 'admin'
  );
$$;

REVOKE ALL ON FUNCTION is_household_member(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION is_household_admin(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION is_household_member(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION is_household_admin(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION claim_initial_household_admin()
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_household_id uuid;
  v_email text;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN false;
  END IF;

  SELECT lower(u.email)
  INTO v_email
  FROM auth.users u
  WHERE u.id = auth.uid()
    AND u.email_confirmed_at IS NOT NULL;

  IF v_email IS NULL THEN
    RETURN false;
  END IF;

  SELECT b.household_id
  INTO v_household_id
  FROM household_admin_bootstrap b
  WHERE lower(b.email) = v_email
  LIMIT 1;

  IF v_household_id IS NULL THEN
    RETURN false;
  END IF;

  INSERT INTO household_members (household_id, user_id, role)
  VALUES (v_household_id, auth.uid(), 'admin')
  ON CONFLICT (household_id, user_id) DO UPDATE SET role = 'admin';

  DELETE FROM household_admin_bootstrap
  WHERE household_id = v_household_id
    AND lower(email) = v_email;

  RETURN true;
END;
$$;

CREATE OR REPLACE FUNCTION create_household(p_name text, p_currency text DEFAULT 'EUR')
RETURNS SETOF households
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_household households%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF NULLIF(trim(p_name), '') IS NULL THEN
    RAISE EXCEPTION 'Household name is required';
  END IF;

  INSERT INTO households (name, currency)
  VALUES (trim(p_name), COALESCE(NULLIF(trim(p_currency), ''), 'EUR'))
  RETURNING * INTO v_household;

  INSERT INTO household_members (household_id, user_id, role)
  VALUES (v_household.id, auth.uid(), 'admin');

  RETURN NEXT v_household;
END;
$$;

CREATE OR REPLACE FUNCTION request_household_access(p_household_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM households WHERE id = p_household_id) THEN
    RAISE EXCEPTION 'Household not found';
  END IF;

  IF EXISTS (
    SELECT 1 FROM household_members
    WHERE household_id = p_household_id AND user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'You already have access to this household';
  END IF;

  INSERT INTO household_access_requests (household_id, user_id, status, requested_at, responded_at)
  VALUES (p_household_id, auth.uid(), 'pending', now(), NULL)
  ON CONFLICT (household_id, user_id)
  DO UPDATE SET
    status = 'pending',
    requested_at = now(),
    responded_at = NULL
  WHERE household_access_requests.status <> 'pending';
END;
$$;

CREATE OR REPLACE FUNCTION get_household_access_requests(p_household_id uuid)
RETURNS TABLE (request_id uuid, email text, requested_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT is_household_admin(p_household_id) THEN
    RAISE EXCEPTION 'Household admin access required';
  END IF;

  RETURN QUERY
  SELECT r.id, u.email::text, r.requested_at
  FROM household_access_requests r
  JOIN auth.users u ON u.id = r.user_id
  WHERE r.household_id = p_household_id
    AND r.status = 'pending'
  ORDER BY r.requested_at;
END;
$$;

CREATE OR REPLACE FUNCTION respond_to_household_access(
  p_request_id uuid,
  p_approve boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_request household_access_requests%ROWTYPE;
BEGIN
  SELECT * INTO v_request
  FROM household_access_requests
  WHERE id = p_request_id
    AND status = 'pending'
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pending access request not found';
  END IF;

  IF NOT is_household_admin(v_request.household_id) THEN
    RAISE EXCEPTION 'Household admin access required';
  END IF;

  IF p_approve THEN
    INSERT INTO household_members (household_id, user_id, role)
    VALUES (v_request.household_id, v_request.user_id, 'member')
    ON CONFLICT (household_id, user_id) DO NOTHING;
  END IF;

  UPDATE household_access_requests
  SET status = CASE WHEN p_approve THEN 'approved' ELSE 'denied' END,
      responded_at = now()
  WHERE id = p_request_id;
END;
$$;

REVOKE ALL ON FUNCTION claim_initial_household_admin() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION create_household(text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION request_household_access(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION get_household_access_requests(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION respond_to_household_access(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION claim_initial_household_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION create_household(text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION request_household_access(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION get_household_access_requests(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION respond_to_household_access(uuid, boolean) TO authenticated;

DO $$
DECLARE
  v_table text;
  v_policy record;
BEGIN
  FOREACH v_table IN ARRAY ARRAY[
    'households',
    'members',
    'categories',
    'transactions',
    'transaction_participants',
    'settlements',
    'rag_documents',
    'household_backups',
    'household_members',
    'household_access_requests'
  ]
  LOOP
    IF to_regclass(format('public.%I', v_table)) IS NOT NULL THEN
      FOR v_policy IN
        SELECT policyname
        FROM pg_policies
        WHERE schemaname = 'public' AND tablename = v_table
      LOOP
        EXECUTE format('DROP POLICY %I ON public.%I', v_policy.policyname, v_table);
      END LOOP;

      EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_table);
      EXECUTE format('REVOKE ALL ON public.%I FROM anon', v_table);
      EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', v_table);
    END IF;
  END LOOP;
END;
$$;

CREATE POLICY household_members_can_read_households
  ON households FOR SELECT TO authenticated
  USING (is_household_member(id));
CREATE POLICY household_admins_can_update_households
  ON households FOR UPDATE TO authenticated
  USING (is_household_admin(id))
  WITH CHECK (is_household_admin(id));
CREATE POLICY household_admins_can_restore_household_rows
  ON households FOR INSERT TO authenticated
  WITH CHECK (is_household_admin(id));

CREATE POLICY household_members_can_read_members
  ON members FOR SELECT TO authenticated
  USING (is_household_member(household_id));
CREATE POLICY household_members_can_manage_members
  ON members FOR ALL TO authenticated
  USING (is_household_member(household_id))
  WITH CHECK (is_household_member(household_id));

CREATE POLICY household_members_can_read_categories
  ON categories FOR SELECT TO authenticated
  USING (is_household_member(household_id));
CREATE POLICY household_members_can_manage_categories
  ON categories FOR ALL TO authenticated
  USING (is_household_member(household_id))
  WITH CHECK (is_household_member(household_id));

CREATE POLICY household_members_can_read_transactions
  ON transactions FOR SELECT TO authenticated
  USING (is_household_member(household_id));
CREATE POLICY household_members_can_write_transactions
  ON transactions FOR INSERT TO authenticated
  WITH CHECK (is_household_member(household_id));
CREATE POLICY household_members_can_update_transactions
  ON transactions FOR UPDATE TO authenticated
  USING (is_household_member(household_id))
  WITH CHECK (is_household_member(household_id));
CREATE POLICY household_admins_can_delete_transactions
  ON transactions FOR DELETE TO authenticated
  USING (is_household_admin(household_id));

CREATE POLICY household_members_can_read_participants
  ON transaction_participants FOR SELECT TO authenticated
  USING (EXISTS (
    SELECT 1 FROM transactions t
    WHERE t.id = transaction_id AND is_household_member(t.household_id)
  ));
CREATE POLICY household_members_can_insert_participants
  ON transaction_participants FOR INSERT TO authenticated
  WITH CHECK (EXISTS (
    SELECT 1 FROM transactions t
    WHERE t.id = transaction_id AND is_household_member(t.household_id)
  ));
CREATE POLICY household_admins_can_update_participants
  ON transaction_participants FOR UPDATE TO authenticated
  USING (EXISTS (
    SELECT 1 FROM transactions t
    WHERE t.id = transaction_id AND is_household_admin(t.household_id)
  ))
  WITH CHECK (EXISTS (
    SELECT 1 FROM transactions t
    WHERE t.id = transaction_id AND is_household_admin(t.household_id)
  ));
CREATE POLICY household_admins_can_delete_participants
  ON transaction_participants FOR DELETE TO authenticated
  USING (EXISTS (
    SELECT 1 FROM transactions t
    WHERE t.id = transaction_id AND is_household_admin(t.household_id)
  ));

CREATE POLICY household_members_can_read_settlements
  ON settlements FOR SELECT TO authenticated
  USING (is_household_member(household_id));
CREATE POLICY household_admins_can_insert_settlements
  ON settlements FOR INSERT TO authenticated
  WITH CHECK (is_household_admin(household_id));
CREATE POLICY household_admins_can_update_settlements
  ON settlements FOR UPDATE TO authenticated
  USING (is_household_admin(household_id))
  WITH CHECK (is_household_admin(household_id));
CREATE POLICY household_admins_can_delete_settlements
  ON settlements FOR DELETE TO authenticated
  USING (is_household_admin(household_id));

CREATE POLICY household_members_can_read_rag_documents
  ON rag_documents FOR SELECT TO authenticated
  USING (household_id IS NOT NULL AND is_household_member(household_id));
CREATE POLICY household_members_can_manage_rag_documents
  ON rag_documents FOR ALL TO authenticated
  USING (household_id IS NOT NULL AND is_household_member(household_id))
  WITH CHECK (household_id IS NOT NULL AND is_household_member(household_id));

CREATE POLICY household_members_can_read_backups
  ON household_backups FOR SELECT TO authenticated
  USING (is_household_member(household_id));
CREATE POLICY household_admins_can_delete_backups
  ON household_backups FOR DELETE TO authenticated
  USING (is_household_admin(household_id));

CREATE POLICY users_can_read_own_household_memberships
  ON household_members FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR is_household_admin(household_id));

CREATE POLICY users_and_admins_can_read_access_requests
  ON household_access_requests FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR is_household_admin(household_id));

REVOKE EXECUTE ON FUNCTION get_member_balances(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION get_category_breakdown(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION get_member_spending(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION get_suggested_settlements(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION get_pairwise_debts(uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION get_total_expenses(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION get_member_balances(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION get_category_breakdown(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION get_member_spending(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION get_suggested_settlements(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION get_pairwise_debts(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION get_total_expenses(uuid) TO authenticated;

REVOKE EXECUTE ON FUNCTION record_settlement(uuid, uuid, uuid, numeric, date, text, uuid, uuid)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION record_settlement(uuid, uuid, uuid, numeric, date, text, uuid, uuid)
  TO authenticated;

ALTER FUNCTION export_household_sql_dump(uuid) RENAME TO export_household_sql_dump_unchecked;
ALTER FUNCTION restore_household_sql_dump(uuid, text) RENAME TO restore_household_sql_dump_unchecked;
REVOKE ALL ON FUNCTION export_household_sql_dump_unchecked(uuid) FROM PUBLIC, anon, authenticated;
ALTER FUNCTION restore_household_sql_dump_unchecked(uuid, text) SECURITY INVOKER;
REVOKE ALL ON FUNCTION restore_household_sql_dump_unchecked(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION restore_household_sql_dump_unchecked(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION export_household_sql_dump(p_household_id uuid)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT is_household_member(p_household_id) THEN
    RAISE EXCEPTION 'Household membership required';
  END IF;
  RETURN export_household_sql_dump_unchecked(p_household_id);
END;
$$;

CREATE OR REPLACE FUNCTION create_household_backup(
  p_household_id uuid,
  p_name text
)
RETURNS SETOF household_backups
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_backup household_backups%ROWTYPE;
BEGIN
  IF NOT is_household_member(p_household_id) THEN
    RAISE EXCEPTION 'Household membership required';
  END IF;

  INSERT INTO household_backups (
    household_id,
    name,
    sql_dump,
    is_trusted_snapshot,
    created_by
  )
  VALUES (
    p_household_id,
    COALESCE(NULLIF(trim(p_name), ''), 'Backup'),
    export_household_sql_dump(p_household_id),
    true,
    auth.uid()
  )
  RETURNING * INTO v_backup;

  RETURN NEXT v_backup;
END;
$$;

CREATE OR REPLACE FUNCTION restore_household_sql_dump(p_household_id uuid, p_sql text)
RETURNS void
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT is_household_admin(p_household_id) THEN
    RAISE EXCEPTION 'Household admin access required';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM household_backups b
    WHERE b.household_id = p_household_id
      AND b.sql_dump = p_sql
      AND b.is_trusted_snapshot
  ) THEN
    RAISE EXCEPTION 'Restore is only available for snapshots created in this household';
  END IF;
  PERFORM restore_household_sql_dump_unchecked(p_household_id, p_sql);
END;
$$;

REVOKE ALL ON FUNCTION export_household_sql_dump(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION create_household_backup(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION restore_household_sql_dump(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION export_household_sql_dump(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION create_household_backup(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION restore_household_sql_dump(uuid, text) TO authenticated;

REVOKE ALL ON household_admin_bootstrap FROM PUBLIC, anon, authenticated;
