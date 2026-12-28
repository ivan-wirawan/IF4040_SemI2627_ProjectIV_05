\set ON_ERROR_STOP on
BEGIN;

CREATE OR REPLACE FUNCTION employees_temporal.temporal_join(
    p_left text, p_right text, p_keys text[])
RETURNS TABLE (left_data jsonb, right_data jsonb, valid_period daterange)
LANGUAGE plpgsql STABLE STRICT
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_condition text;
BEGIN
    SELECT string_agg(format('l.%1$I = r.%1$I', k), ' AND ') INTO v_condition
    FROM unnest(p_keys) AS k;

    IF v_condition IS NULL THEN
        RAISE EXCEPTION 'temporal_join needs at least one join key';
    END IF;

    RETURN QUERY EXECUTE format(
        $q$
        SELECT to_jsonb(l) - ARRAY['valid_period', 'from_date', 'to_date'],
               to_jsonb(r) - ARRAY['valid_period', 'from_date', 'to_date'],
               l.valid_period * r.valid_period
        FROM (%s) AS l
        JOIN (%s) AS r ON %s AND l.valid_period && r.valid_period
        ORDER BY 1, 3, 2
        $q$, p_left, p_right, v_condition);
END
$fn$;

COMMENT ON FUNCTION employees_temporal.temporal_join(text, text, text[]) IS
'Equijoin on p_keys restricted to the intersection of both valid periods';

COMMIT;
