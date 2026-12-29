-- Temporal projection, plus two helpers shared by files 05 to 08 (run them in order).
--
-- Files 05 to 08 follow the algebra of Snodgrass' tuple-timestamped model, valid time only.
-- Input: a table or view (regclass) that has a column valid_period daterange. valid_period,
-- from_date and to_date are timestamp attributes; every other column is a non-timestamp attribute.
-- Rows with an empty or NULL valid_period hold at no time and are ignored.
-- Output: the non-timestamp attributes, then valid_period. The functions return SETOF record, so
-- the caller names the columns:
--   SELECT * FROM temporal_projection('titles', ARRAY['title']) AS t(title varchar, valid_period daterange);
-- Results are sets (no identical rows) and are NOT coalesced.
--
-- projection = {z | EXISTS x IN r (z[D] = x[D] AND z[V] = x[V])}
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path = employees_temporal, public;

CREATE OR REPLACE FUNCTION employees_temporal.temporal_attributes(
    p_rel regclass, OUT names text[], OUT types oid[])
LANGUAGE plpgsql STABLE
SET search_path = employees_temporal, public
AS $fn$
BEGIN
    IF p_rel IS NULL THEN
        RAISE EXCEPTION 'relation must not be NULL';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_attribute
                   WHERE attrelid = p_rel AND attname = 'valid_period'
                     AND atttypid = 'daterange'::regtype AND NOT attisdropped) THEN
        RAISE EXCEPTION 'relation % is not a valid-time relation: column valid_period daterange is missing', p_rel;
    END IF;
    SELECT array_agg(attname::text ORDER BY attnum), array_agg(atttypid ORDER BY attnum)
    INTO names, types
    FROM pg_attribute
    WHERE attrelid = p_rel AND attnum > 0 AND NOT attisdropped
      AND attname NOT IN ('valid_period', 'from_date', 'to_date');
    IF names IS NULL THEN
        RAISE EXCEPTION 'relation % has no non-timestamp attributes', p_rel;
    END IF;
END
$fn$;

-- 'a, b' for ARRAY['a','b'], each name quoted when needed.
CREATE OR REPLACE FUNCTION employees_temporal.temporal_column_list(p_names text[])
RETURNS text
LANGUAGE sql IMMUTABLE STRICT
AS $fn$ SELECT string_agg(quote_ident(n), ', ' ORDER BY i) FROM unnest(p_names) WITH ORDINALITY AS u(n, i) $fn$;

CREATE OR REPLACE FUNCTION employees_temporal.temporal_projection(p_rel regclass, p_attributes text[])
RETURNS SETOF record
LANGUAGE plpgsql STABLE
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_names text[] := (temporal_attributes(p_rel)).names;
    v_unknown text;
BEGIN
    IF coalesce(cardinality(p_attributes), 0) = 0 THEN
        RAISE EXCEPTION 'temporal projection needs at least one attribute';
    END IF;
    SELECT string_agg(coalesce(n, 'NULL'), ', ') INTO v_unknown
    FROM unnest(p_attributes) AS n WHERE n IS NULL OR n <> ALL (v_names);
    IF v_unknown IS NOT NULL THEN
        RAISE EXCEPTION 'not a non-timestamp attribute of %: %', p_rel, v_unknown
            USING HINT = format('Available attributes: %s.', array_to_string(v_names, ', '));
    END IF;
    RETURN QUERY EXECUTE format(
        'SELECT DISTINCT %s, valid_period FROM %s WHERE NOT isempty(valid_period)',
        temporal_column_list(p_attributes), p_rel);
END
$fn$;

COMMENT ON FUNCTION employees_temporal.temporal_attributes(regclass) IS 'Non-timestamp attributes (names, type oids) of a valid-time relation; error if valid_period daterange is missing';
COMMENT ON FUNCTION employees_temporal.temporal_column_list(text[]) IS 'Quoted, comma separated column list';
COMMENT ON FUNCTION employees_temporal.temporal_projection(regclass, text[]) IS 'Temporal projection to the given attributes, keeping each valid_period; duplicates removed, not coalesced';

COMMIT;
