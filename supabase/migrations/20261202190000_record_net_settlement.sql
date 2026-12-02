CREATE OR REPLACE FUNCTION record_household_settlement(
  p_household_id uuid,
  p_from_member_id uuid,
  p_to_member_id uuid,
  p_amount numeric,
  p_date date,
  p_note text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT is_household_admin(p_household_id) THEN
    RAISE EXCEPTION 'Household admin access required';
  END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Settlement amount must be greater than zero';
  END IF;
  IF p_from_member_id = p_to_member_id THEN
    RAISE EXCEPTION 'Settlement members must be different';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM members
    WHERE id = p_from_member_id AND household_id = p_household_id
  ) OR NOT EXISTS (
    SELECT 1
    FROM members
    WHERE id = p_to_member_id AND household_id = p_household_id
  ) THEN
    RAISE EXCEPTION 'Settlement members do not belong to household';
  END IF;

  INSERT INTO settlements (
    household_id,
    from_member_id,
    to_member_id,
    amount,
    date,
    note
  )
  VALUES (
    p_household_id,
    p_from_member_id,
    p_to_member_id,
    p_amount,
    COALESCE(p_date, CURRENT_DATE),
    trim(COALESCE(p_note, ''))
  );
END;
$$;

REVOKE ALL ON FUNCTION record_household_settlement(uuid, uuid, uuid, numeric, date, text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION record_household_settlement(uuid, uuid, uuid, numeric, date, text)
  TO authenticated;
