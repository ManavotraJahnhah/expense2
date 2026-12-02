ALTER TABLE household_members
  ADD COLUMN IF NOT EXISTS member_id uuid REFERENCES members(id) ON DELETE SET NULL;

CREATE UNIQUE INDEX IF NOT EXISTS household_members_member_id_unique
  ON household_members (household_id, member_id)
  WHERE member_id IS NOT NULL;

DROP FUNCTION respond_to_household_access(uuid, boolean);

CREATE FUNCTION respond_to_household_access(
  p_request_id uuid,
  p_approve boolean,
  p_member_id uuid DEFAULT NULL,
  p_member_name text DEFAULT NULL,
  p_member_color text DEFAULT '#3B82F6'
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_request household_access_requests%ROWTYPE;
  v_member_id uuid := p_member_id;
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
    IF v_member_id IS NULL THEN
      IF NULLIF(trim(p_member_name), '') IS NULL THEN
        RAISE EXCEPTION 'Choose an existing expense member or provide a name for a new one';
      END IF;
      IF p_member_color IS NULL OR p_member_color !~ '^#[0-9A-Fa-f]{6}$' THEN
        RAISE EXCEPTION 'Invalid member color';
      END IF;

      INSERT INTO members (household_id, name, color)
      VALUES (v_request.household_id, trim(p_member_name), p_member_color)
      RETURNING id INTO v_member_id;
    ELSIF NOT EXISTS (
      SELECT 1
      FROM members
      WHERE id = v_member_id
        AND household_id = v_request.household_id
    ) THEN
      RAISE EXCEPTION 'Selected expense member does not belong to this household';
    END IF;

    INSERT INTO household_members (household_id, user_id, role, member_id)
    VALUES (v_request.household_id, v_request.user_id, 'member', v_member_id)
    ON CONFLICT (household_id, user_id)
    DO UPDATE SET member_id = EXCLUDED.member_id;
  END IF;

  UPDATE household_access_requests
  SET status = CASE WHEN p_approve THEN 'approved' ELSE 'denied' END,
      responded_at = now()
  WHERE id = p_request_id;
END;
$$;

REVOKE ALL ON FUNCTION respond_to_household_access(uuid, boolean, uuid, text, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION respond_to_household_access(uuid, boolean, uuid, text, text)
  TO authenticated;
