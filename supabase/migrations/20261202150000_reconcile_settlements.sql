ALTER TABLE settlements
  ADD COLUMN IF NOT EXISTS transaction_id uuid REFERENCES transactions(id) ON DELETE SET NULL;

ALTER TABLE transaction_participants
  ADD COLUMN IF NOT EXISTS paid_amount numeric NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS is_paid boolean NOT NULL DEFAULT false;

DO $$
DECLARE
  v_pair record;
  v_participant record;
  v_paid numeric;
  v_remaining numeric;
  v_apply numeric;
BEGIN
  FOR v_pair IN
    SELECT
      household_id,
      from_member_id,
      to_member_id,
      SUM(amount) AS settled
    FROM settlements
    WHERE from_member_id <> to_member_id
    GROUP BY household_id, from_member_id, to_member_id
  LOOP
    SELECT COALESCE(SUM(tp.paid_amount), 0)
    INTO v_paid
    FROM transaction_participants tp
    JOIN transactions t ON t.id = tp.transaction_id
    WHERE t.household_id = v_pair.household_id
      AND tp.member_id = v_pair.from_member_id
      AND t.payer_id = v_pair.to_member_id;

    v_remaining := GREATEST(v_pair.settled - v_paid, 0);

    FOR v_participant IN
      SELECT
        tp.id,
        COALESCE(tp.computed_share, 0) AS computed_share,
        COALESCE(tp.paid_amount, 0) AS paid_amount
      FROM transaction_participants tp
      JOIN transactions t ON t.id = tp.transaction_id
      WHERE t.household_id = v_pair.household_id
        AND tp.member_id = v_pair.from_member_id
        AND t.payer_id = v_pair.to_member_id
      ORDER BY t.date, t.created_at, tp.created_at, tp.id
      FOR UPDATE OF tp
    LOOP
      EXIT WHEN v_remaining <= 0.01;

      v_apply := LEAST(
        v_remaining,
        GREATEST(v_participant.computed_share - v_participant.paid_amount, 0)
      );

      IF v_apply > 0 THEN
        UPDATE transaction_participants
        SET paid_amount = v_participant.paid_amount + v_apply,
            is_paid = v_participant.paid_amount + v_apply >= v_participant.computed_share
        WHERE id = v_participant.id;

        v_remaining := v_remaining - v_apply;
      END IF;
    END LOOP;
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION record_settlement(
  p_household_id uuid,
  p_from_member_id uuid,
  p_to_member_id uuid,
  p_amount numeric,
  p_date date,
  p_note text,
  p_transaction_participant_id uuid,
  p_transaction_id uuid
)
RETURNS TABLE (
  id uuid,
  household_id uuid,
  from_member_id uuid,
  to_member_id uuid,
  transaction_id uuid,
  amount numeric,
  date date,
  note text,
  created_at timestamptz
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_participant transaction_participants%ROWTYPE;
  v_total_remaining numeric;
  v_remaining numeric := p_amount;
  v_apply numeric;
  v_transaction_id uuid := p_transaction_id;
BEGIN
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

  IF p_transaction_participant_id IS NOT NULL THEN
    SELECT tp.*
    INTO v_participant
    FROM transaction_participants tp
    JOIN transactions t ON t.id = tp.transaction_id
    WHERE tp.id = p_transaction_participant_id
      AND tp.member_id = p_from_member_id
      AND t.payer_id = p_to_member_id
      AND t.household_id = p_household_id
    FOR UPDATE OF tp;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Transaction participant not found for settlement';
    END IF;

    v_transaction_id := v_participant.transaction_id;
    v_total_remaining := GREATEST(
      COALESCE(v_participant.computed_share, 0) - COALESCE(v_participant.paid_amount, 0),
      0
    );

    IF p_amount > v_total_remaining + 0.005 THEN
      RAISE EXCEPTION 'Settlement exceeds the transaction participant debt';
    END IF;

    UPDATE transaction_participants
    SET paid_amount = COALESCE(paid_amount, 0) + p_amount,
        is_paid = COALESCE(paid_amount, 0) + p_amount >= COALESCE(computed_share, 0)
    WHERE transaction_participants.id = v_participant.id;
  ELSIF p_transaction_id IS NOT NULL THEN
    SELECT tp.*
    INTO v_participant
    FROM transaction_participants tp
    JOIN transactions t ON t.id = tp.transaction_id
    WHERE tp.transaction_id = p_transaction_id
      AND tp.member_id = p_from_member_id
      AND t.payer_id = p_to_member_id
      AND t.household_id = p_household_id
    FOR UPDATE OF tp;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Transaction participant not found for settlement';
    END IF;

    v_total_remaining := GREATEST(
      COALESCE(v_participant.computed_share, 0) - COALESCE(v_participant.paid_amount, 0),
      0
    );

    IF p_amount > v_total_remaining + 0.005 THEN
      RAISE EXCEPTION 'Settlement exceeds the transaction participant debt';
    END IF;

    UPDATE transaction_participants
    SET paid_amount = COALESCE(paid_amount, 0) + p_amount,
        is_paid = COALESCE(paid_amount, 0) + p_amount >= COALESCE(computed_share, 0)
    WHERE transaction_participants.id = v_participant.id;
  ELSE
    SELECT COALESCE(SUM(
      GREATEST(COALESCE(tp.computed_share, 0) - COALESCE(tp.paid_amount, 0), 0)
    ), 0)
    INTO v_total_remaining
    FROM transaction_participants tp
    JOIN transactions t ON t.id = tp.transaction_id
    WHERE t.household_id = p_household_id
      AND tp.member_id = p_from_member_id
      AND t.payer_id = p_to_member_id;

    IF p_amount > v_total_remaining + 0.005 THEN
      RAISE EXCEPTION 'Settlement exceeds the outstanding debt between these members';
    END IF;

    FOR v_participant IN
      SELECT tp.*
      FROM transaction_participants tp
      JOIN transactions t ON t.id = tp.transaction_id
      WHERE t.household_id = p_household_id
        AND tp.member_id = p_from_member_id
        AND t.payer_id = p_to_member_id
        AND COALESCE(tp.computed_share, 0) > COALESCE(tp.paid_amount, 0)
      ORDER BY t.date, t.created_at, tp.created_at, tp.id
      FOR UPDATE OF tp
    LOOP
      EXIT WHEN v_remaining <= 0;

      v_apply := LEAST(
        v_remaining,
        GREATEST(
          COALESCE(v_participant.computed_share, 0) - COALESCE(v_participant.paid_amount, 0),
          0
        )
      );

      UPDATE transaction_participants
      SET paid_amount = COALESCE(paid_amount, 0) + v_apply,
          is_paid = COALESCE(paid_amount, 0) + v_apply >= COALESCE(computed_share, 0)
      WHERE transaction_participants.id = v_participant.id;

      v_remaining := v_remaining - v_apply;
    END LOOP;

    IF v_remaining > 0.005 THEN
      RAISE EXCEPTION 'Outstanding debt changed while recording settlement';
    END IF;
  END IF;

  RETURN QUERY
  INSERT INTO settlements (
    household_id,
    from_member_id,
    to_member_id,
    transaction_id,
    amount,
    date,
    note
  )
  VALUES (
    p_household_id,
    p_from_member_id,
    p_to_member_id,
    v_transaction_id,
    p_amount,
    p_date,
    trim(COALESCE(p_note, ''))
  )
  RETURNING
    settlements.id,
    settlements.household_id,
    settlements.from_member_id,
    settlements.to_member_id,
    settlements.transaction_id,
    settlements.amount,
    settlements.date,
    settlements.note,
    settlements.created_at;
END;
$$;

GRANT EXECUTE ON FUNCTION record_settlement(uuid, uuid, uuid, numeric, date, text, uuid, uuid) TO anon;

CREATE OR REPLACE FUNCTION get_pairwise_debts(p_household_id uuid)
RETURNS TABLE (
  from_member_id uuid,
  from_name text,
  from_color text,
  to_member_id uuid,
  to_name text,
  to_color text,
  amount numeric,
  transaction_details jsonb
)
LANGUAGE sql
STABLE
AS $$
  SELECT
    tp.member_id AS from_member_id,
    fm.name AS from_name,
    fm.color AS from_color,
    t.payer_id AS to_member_id,
    tm.name AS to_name,
    tm.color AS to_color,
    ROUND(SUM(COALESCE(tp.computed_share, 0) - COALESCE(tp.paid_amount, 0)), 2) AS amount,
    jsonb_build_object(
      'id', t.id,
      'title', t.title,
      'date', t.date,
      'computedShare', ROUND(SUM(COALESCE(tp.computed_share, 0)), 2),
      'paidAmount', ROUND(SUM(COALESCE(tp.paid_amount, 0)), 2),
      'remaining', ROUND(SUM(COALESCE(tp.computed_share, 0) - COALESCE(tp.paid_amount, 0)), 2),
      'transaction_participant_id', tp.id
    ) AS transaction_details
  FROM transaction_participants tp
  JOIN transactions t ON t.id = tp.transaction_id
  JOIN members fm ON fm.id = tp.member_id
  JOIN members tm ON tm.id = t.payer_id
  WHERE t.household_id = p_household_id
    AND tp.member_id <> t.payer_id
    AND t.payer_id IS NOT NULL
  GROUP BY
    t.id,
    t.title,
    t.date,
    tp.id,
    tp.member_id,
    fm.name,
    fm.color,
    t.payer_id,
    tm.name,
    tm.color
  HAVING SUM(COALESCE(tp.computed_share, 0) - COALESCE(tp.paid_amount, 0)) > 0.01
  ORDER BY MAX(tp.created_at) DESC;
$$;

GRANT EXECUTE ON FUNCTION get_pairwise_debts(uuid) TO anon;
