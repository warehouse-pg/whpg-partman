CREATE FUNCTION @extschema@.config_cleanup(
    p_parent_table text
    , p_config_table boolean DEFAULT true
    , p_config_sub_table boolean DEFAULT true
    , p_template_table boolean DEFAULT true
)
    RETURNS void
    LANGUAGE plpgsql
    AS $$
DECLARE

v_parent_table              text;
v_sub_parent                text;
v_template_schemaname       text;
v_template_siblings         int;
v_template_table            text;
v_template_tablename        text;
v_rowcount                  int = 0;

BEGIN
/*
 * Function to remove a partition set's configuration from pg_partman, e.g. after its parent table was dropped.
 * Adapted from config_cleanup() of pg_partman 5.4.0. The partition set itself is not touched.
 */

SELECT parent_table, template_table
INTO v_parent_table, v_template_table
FROM @extschema@.part_config
WHERE parent_table = p_parent_table;

-- WHPG: the ON DELETE CASCADE foreign key from part_config_sub to part_config is not enforced, so a
-- part_config_sub row can be left behind without its part_config row. Accept a set with only that row.
SELECT sub_parent INTO v_sub_parent FROM @extschema@.part_config_sub WHERE sub_parent = p_parent_table;

IF v_parent_table IS NULL AND v_sub_parent IS NULL THEN
    RAISE EXCEPTION 'No configuration found in pg_partman for given parent table: %', p_parent_table;
END IF;

IF p_template_table AND v_parent_table IS NOT NULL THEN

    IF v_template_table IS NULL THEN
        RAISE NOTICE 'No template table found in part_config for given parent table (%)', v_parent_table;
    ELSE
        -- Keep a template table that another partition set still uses, as undo_partition() does, or that the
        -- given partition set's part_config row still points to because p_config_table is false
        SELECT count(*) INTO v_template_siblings
        FROM @extschema@.part_config
        WHERE template_table = v_template_table
        AND (parent_table <> p_parent_table OR NOT p_config_table);

        SELECT n.nspname
            , c.relname
        INTO v_template_schemaname
            , v_template_tablename
        FROM pg_catalog.pg_class c
        JOIN pg_catalog.pg_namespace n ON c.relnamespace = n.oid
        WHERE n.nspname = split_part(v_template_table, '.', 1)::name
        AND c.relname = split_part(v_template_table, '.', 2)::name;

        IF v_template_tablename IS NULL THEN
            RAISE WARNING 'Template table in part_config (%) for given parent table (%) does not exist in the PostgreSQL catalog.', v_template_table, p_parent_table;
        ELSIF v_template_siblings > 0 THEN
            RAISE NOTICE 'Template table (%) is still used by a partition set in part_config and was not dropped.', v_template_table;
        ELSE
            EXECUTE format('DROP TABLE %I.%I', v_template_schemaname, v_template_tablename);
            RAISE NOTICE 'Dropped template table: %', v_template_table;
        END IF;

    END IF;

END IF;

IF p_config_table THEN
    DELETE FROM @extschema@.part_config WHERE parent_table = p_parent_table;
    GET DIAGNOSTICS v_rowcount = ROW_COUNT;
    IF v_rowcount > 0 THEN
        RAISE NOTICE 'Configuration for given table (%) successfully removed from part_config table.', p_parent_table;
    ELSE
        RAISE NOTICE 'No configuration for given table (%) found in part_config.', p_parent_table;
    END IF;
END IF;

v_rowcount = 0;

-- WHPG: removing the part_config row also removes the part_config_sub row, as the cascade does in PostgreSQL
IF p_config_sub_table OR p_config_table THEN
    DELETE FROM @extschema@.part_config_sub WHERE sub_parent = p_parent_table;
    GET DIAGNOSTICS v_rowcount = ROW_COUNT;
    IF v_rowcount > 0 THEN
        RAISE NOTICE 'Configuration for given table (%) successfully removed from part_config_sub table.', p_parent_table;
    ELSE
        RAISE NOTICE 'No configuration for given table (%) found in part_config_sub.', p_parent_table;
    END IF;
END IF;

END
$$;
