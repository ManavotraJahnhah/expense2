CREATE OR REPLACE FUNCTION get_household_user_links(p_household_id uuid)
RETURNS TABLE (
  user_id uuid,
  email text,
  role text,
  member_id uuid,
  member_name text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT is_household_admin(p_household_id) THEN
    RAISE EXCEPTION 'Household admin access required';
  END IF;

  RETURN QUERY
  SELECT hm.user_id, u.email::text, hm.role, hm.member_id, m.name
  FROM household_members hm
  JOIN auth.users u ON u.id = hm.user_id
  LEFT JOIN members m ON m.id = hm.member_id
  WHERE hm.household_id = p_household_id
  ORDER BY lower(u.email);
END;
$$;

CREATE OR REPLACE FUNCTION link_household_user_to_member(
  p_household_id uuid,
  p_user_id uuid,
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
  v_member_id uuid := p_member_id;
BEGIN
  IF NOT is_household_admin(p_household_id) OR NOT EXISTS (
    SELECT 1
    FROM household_members hm
    WHERE hm.household_id = p_household_id
      AND hm.user_id = p_user_id
  ) THEN
    RAISE EXCEPTION 'Household account not found or admin access required';
  END IF;

  IF v_member_id IS NULL THEN
    IF NULLIF(trim(p_member_name), '') IS NULL THEN
      RAISE EXCEPTION 'Choose an existing expense member or provide a name for a new one';
    END IF;
    IF p_member_color IS NULL OR p_member_color !~ '^#[0-9A-Fa-f]{6}$' THEN
      RAISE EXCEPTION 'Invalid member color';
    END IF;

    INSERT INTO members (household_id, name, color)
    VALUES (p_household_id, trim(p_member_name), p_member_color)
    RETURNING id INTO v_member_id;
  ELSIF NOT EXISTS (
    SELECT 1
    FROM members
    WHERE id = v_member_id
      AND household_id = p_household_id
  ) THEN
    RAISE EXCEPTION 'Selected expense member does not belong to this household';
  END IF;

  UPDATE household_members
  SET member_id = v_member_id
  WHERE household_id = p_household_id
    AND user_id = p_user_id;
END;
$$;

REVOKE ALL ON FUNCTION get_household_user_links(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION link_household_user_to_member(uuid, uuid, uuid, text, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION get_household_user_links(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION link_household_user_to_member(uuid, uuid, uuid, text, text)
  TO authenticated;
