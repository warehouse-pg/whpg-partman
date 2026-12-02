-- ########## WHPG: CONFIGURATION LEFT BEHIND BY DROP TABLE ##########
-- A plain DROP TABLE of a parent leaves its configuration in part_config. run_maintenance() must only skip that
-- partition set and still maintain the others, create_parent() must report the configuration on a re-created table
-- with the same name, and config_cleanup() must remove it. The ON DELETE CASCADE foreign key from part_config_sub to
-- part_config is not enforced in WarehousePG, so config_cleanup(), undo_partition(), drop_partition_id() and
-- drop_partition_time() must remove part_config_sub rows themselves.

\set ON_ERROR_ROLLBACK 1
\set ON_ERROR_STOP true

BEGIN;
SELECT set_config('search_path','partman, public',false);

SELECT plan(45);
CREATE SCHEMA partman_test;

CREATE TABLE partman_test.dropped_taptest_table (col1 bigint NOT NULL, col2 text)
    USING heap DISTRIBUTED BY (col1) PARTITION BY RANGE (col1);
CREATE TABLE partman_test.kept_taptest_table (col1 bigint NOT NULL, col2 text)
    USING heap DISTRIBUTED BY (col1) PARTITION BY RANGE (col1);

SELECT create_parent('partman_test.dropped_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false);
SELECT create_parent('partman_test.kept_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false);
INSERT INTO partman_test.kept_taptest_table VALUES (generate_series(1,25), 'stuff');

DROP TABLE partman_test.dropped_taptest_table;

-- run_maintenance() skips the dropped partition set with a WARNING and maintains the other one
SELECT lives_ok($$SELECT run_maintenance(p_jobmon := false)$$
    , 'run_maintenance() does not fail when the parent table of a partition set was dropped');
SELECT has_table('partman_test', 'kept_taptest_table_p30', 'Check kept_taptest_table_p30 was created by run_maintenance()');
SELECT has_table('partman_test', 'kept_taptest_table_p40', 'Check kept_taptest_table_p40 was created by run_maintenance()');
SELECT lives_ok($$SELECT run_maintenance('partman_test.dropped_taptest_table', p_jobmon := false)$$
    , 'run_maintenance() on the dropped partition set alone does not fail');

-- create_parent() on a re-created table with the same name reports the old configuration
CREATE TABLE partman_test.dropped_taptest_table (col1 bigint NOT NULL, col2 text, col3 text)
    USING heap DISTRIBUTED BY (col1) PARTITION BY RANGE (col1);
SELECT throws_like($$SELECT create_parent('partman_test.dropped_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false)$$
    , '%pg_partman already has a configuration for given parent table: partman_test.dropped_taptest_table%'
    , 'create_parent() reports the configuration left behind by DROP TABLE');
SELECT hasnt_column('partman', 'template_partman_test_dropped_taptest_table', 'col3'
    , 'Check the old template table was not changed by create_parent()');

-- config_cleanup() removes the configuration and the template table, and nothing of the other partition set
SELECT lives_ok($$SELECT config_cleanup('partman_test.dropped_taptest_table')$$, 'config_cleanup() on the dropped partition set');
SELECT is_empty($$SELECT * FROM part_config WHERE parent_table = 'partman_test.dropped_taptest_table'$$
    , 'Check config_cleanup() removed the part_config row');
SELECT hasnt_table('partman', 'template_partman_test_dropped_taptest_table', 'Check config_cleanup() dropped the template table');
SELECT isnt_empty($$SELECT * FROM part_config WHERE parent_table = 'partman_test.kept_taptest_table'$$
    , 'Check config_cleanup() kept the part_config row of the other partition set');
SELECT has_table('partman', 'template_partman_test_kept_taptest_table', 'Check config_cleanup() kept the template table of the other partition set');
SELECT throws_like($$SELECT config_cleanup('partman_test.dropped_taptest_table')$$
    , '%No configuration found in pg_partman for given parent table: partman_test.dropped_taptest_table%'
    , 'config_cleanup() reports a parent table without configuration');

-- The re-created table can be managed again, with a new template table
SELECT lives_ok($$SELECT create_parent('partman_test.dropped_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false)$$
    , 'create_parent() on the re-created table after config_cleanup()');
SELECT has_table('partman_test', 'dropped_taptest_table_p0', 'Check dropped_taptest_table_p0 exists');
SELECT has_column('partman', 'template_partman_test_dropped_taptest_table', 'col3'
    , 'Check create_parent() made a new template table from the re-created table');

-- Sub-partitioned set: the part_config_sub row goes with the part_config row, and the template table shared with
-- the sub-partition parents is only dropped with the last of them
CREATE TABLE partman_test.sub_taptest_table (col1 bigint NOT NULL, col2 text)
    USING heap DISTRIBUTED BY (col1) PARTITION BY RANGE (col1);
SELECT create_parent('partman_test.sub_taptest_table', 'col1', 'native', '100', p_premake := 1, p_jobmon := false);
SELECT create_sub_parent('partman_test.sub_taptest_table', 'col1', 'native', '10', p_premake := 1, p_jobmon := false, p_native_check := 'yes');
SELECT isnt_empty($$SELECT * FROM part_config_sub WHERE sub_parent = 'partman_test.sub_taptest_table'$$
    , 'Check sub_taptest_table has a part_config_sub row');
SELECT results_eq($$SELECT parent_table::text COLLATE "default" FROM part_config WHERE parent_table LIKE 'partman_test.sub_taptest_table_p%' ORDER BY 1$$
    , ARRAY['partman_test.sub_taptest_table_p0', 'partman_test.sub_taptest_table_p100']
    , 'Check the sub-partition parents of sub_taptest_table are configured');

DROP TABLE partman_test.sub_taptest_table;

-- Removing the part_config row also removes the part_config_sub row, as the cascade does in PostgreSQL
SELECT lives_ok($$SELECT config_cleanup('partman_test.sub_taptest_table', p_config_sub_table := false)$$
    , 'config_cleanup() on the dropped sub-partitioned set');
SELECT is_empty($$SELECT * FROM part_config_sub WHERE sub_parent = 'partman_test.sub_taptest_table'$$
    , 'Check config_cleanup() removed the part_config_sub row with the part_config row');
SELECT has_table('partman', 'template_partman_test_sub_taptest_table'
    , 'Check config_cleanup() kept the template table still used by the sub-partition parents');
SELECT lives_ok($$SELECT config_cleanup('partman_test.sub_taptest_table_p0')$$, 'config_cleanup() on sub_taptest_table_p0');
SELECT lives_ok($$SELECT config_cleanup('partman_test.sub_taptest_table_p100')$$, 'config_cleanup() on sub_taptest_table_p100');
SELECT hasnt_table('partman', 'template_partman_test_sub_taptest_table'
    , 'Check config_cleanup() dropped the template table with its last partition set');

-- undo_partition() of a sub-partitioned set removes its part_config_sub row, so a re-created table with the same
-- name is not sub-partitioned with the old settings
CREATE TABLE partman_test.undo_taptest_table (col1 bigint NOT NULL, col2 text)
    USING heap DISTRIBUTED BY (col1) PARTITION BY RANGE (col1);
CREATE TABLE partman_test.undo_target (col1 bigint NOT NULL, col2 text) USING heap DISTRIBUTED BY (col1);
SELECT create_parent('partman_test.undo_taptest_table', 'col1', 'native', '100', p_premake := 1, p_jobmon := false);
SELECT create_sub_parent('partman_test.undo_taptest_table', 'col1', 'native', '10', p_premake := 1, p_jobmon := false, p_native_check := 'yes');
-- Undo from the lowest level up
SELECT lives_ok($$SELECT undo_partition('partman_test.undo_taptest_table_p0', p_batch_count := 100, p_target_table := 'partman_test.undo_target', p_keep_table := false)$$
    , 'undo_partition() of sub-partition parent undo_taptest_table_p0');
SELECT lives_ok($$SELECT undo_partition('partman_test.undo_taptest_table_p100', p_batch_count := 100, p_target_table := 'partman_test.undo_target', p_keep_table := false)$$
    , 'undo_partition() of sub-partition parent undo_taptest_table_p100');
SELECT lives_ok($$SELECT undo_partition('partman_test.undo_taptest_table', p_batch_count := 100, p_target_table := 'partman_test.undo_target', p_keep_table := false)$$
    , 'undo_partition() of sub-partitioned undo_taptest_table');
SELECT is_empty($$SELECT * FROM part_config WHERE parent_table = 'partman_test.undo_taptest_table'$$
    , 'Check undo_partition() removed the part_config row');
SELECT is_empty($$SELECT * FROM part_config_sub WHERE sub_parent = 'partman_test.undo_taptest_table'$$
    , 'Check undo_partition() removed the part_config_sub row');

DROP TABLE partman_test.undo_taptest_table;
CREATE TABLE partman_test.undo_taptest_table (col1 bigint NOT NULL, col2 text)
    USING heap DISTRIBUTED BY (col1) PARTITION BY RANGE (col1);
SELECT lives_ok($$SELECT create_parent('partman_test.undo_taptest_table', 'col1', 'native', '100', p_premake := 1, p_jobmon := false)$$
    , 'create_parent() on the re-created undo_taptest_table');
SELECT results_eq($$SELECT c.relkind::text FROM pg_catalog.pg_class c WHERE c.oid = 'partman_test.undo_taptest_table_p0'::regclass$$
    , ARRAY['r']
    , 'Check undo_taptest_table_p0 is not sub-partitioned with the old settings');

-- drop_partition_id() retention of a sub-partition parent that is itself sub-partitioned removes its part_config_sub row
CREATE TABLE partman_test.ret_taptest_table (col1 bigint NOT NULL, col2 text)
    USING heap DISTRIBUTED BY (col1) PARTITION BY RANGE (col1);
SELECT create_parent('partman_test.ret_taptest_table', 'col1', 'native', '100', p_premake := 1, p_jobmon := false);
SELECT create_sub_parent('partman_test.ret_taptest_table', 'col1', 'native', '10', p_premake := 1, p_jobmon := false, p_native_check := 'yes');
SELECT create_sub_parent('partman_test.ret_taptest_table_p0', 'col1', 'native', '5', p_premake := 1, p_jobmon := false, p_native_check := 'yes');
SELECT isnt_empty($$SELECT * FROM part_config_sub WHERE sub_parent = 'partman_test.ret_taptest_table_p0'$$
    , 'Check ret_taptest_table_p0 has a part_config_sub row');
INSERT INTO partman_test.ret_taptest_table VALUES (generate_series(1,199), 'stuff');
SELECT is(drop_partition_id('partman_test.ret_taptest_table', p_retention := '50', p_keep_table := false), 1
    , 'drop_partition_id() dropped ret_taptest_table_p0');
SELECT hasnt_table('partman_test', 'ret_taptest_table_p0', 'Check ret_taptest_table_p0 was dropped');
SELECT is_empty($$SELECT * FROM part_config_sub WHERE sub_parent = 'partman_test.ret_taptest_table_p0'$$
    , 'Check drop_partition_id() removed the part_config_sub row of ret_taptest_table_p0');
-- The CASCADE drop of ret_taptest_table_p0 also dropped its own sub-partition parents; their configuration goes too
SELECT is_empty($$SELECT * FROM part_config WHERE parent_table LIKE 'partman\_test.ret\_taptest\_table\_p0%'$$
    , 'Check drop_partition_id() removed the part_config rows of the sub-partition parents of ret_taptest_table_p0');
SELECT is_empty($$SELECT * FROM part_config_sub WHERE sub_parent LIKE 'partman\_test.ret\_taptest\_table\_p0%'$$
    , 'Check drop_partition_id() removed the part_config_sub rows below ret_taptest_table_p0');
SELECT isnt_empty($$SELECT * FROM part_config WHERE parent_table = 'partman_test.ret_taptest_table_p100'$$
    , 'Check drop_partition_id() kept the part_config row of ret_taptest_table_p100');

-- drop_partition_time() retention of a sub-partition parent that is itself sub-partitioned removes the configuration
-- of its own sub-partition parents
CREATE TABLE partman_test.tret_taptest_table (col1 bigint NOT NULL, col2 text, col3 timestamptz NOT NULL DEFAULT now())
    USING heap DISTRIBUTED BY (col1) PARTITION BY RANGE (col3);
SELECT create_parent('partman_test.tret_taptest_table', 'col3', 'native', 'daily', p_premake := 1, p_jobmon := false
    , p_start_partition := (CURRENT_TIMESTAMP - '5 days'::interval)::text);
SELECT create_sub_parent('partman_test.tret_taptest_table', 'col1', 'native', '100', p_premake := 1, p_jobmon := false, p_native_check := 'yes');
SELECT partition_schemaname||'.'||partition_tablename AS tret_oldest
    FROM show_partitions('partman_test.tret_taptest_table', 'ASC') LIMIT 1 \gset
SELECT create_sub_parent(:'tret_oldest', 'col1', 'native', '10', p_premake := 1, p_jobmon := false, p_native_check := 'yes');
SELECT isnt_empty(format($$SELECT * FROM part_config WHERE parent_table LIKE %L$$, replace(:'tret_oldest', '_', '\_')||'\_p%')
    , 'Check the oldest child of tret_taptest_table has configured sub-partition parents');
SELECT cmp_ok(drop_partition_time('partman_test.tret_taptest_table', p_retention := '2 days', p_keep_table := false), '>', 0
    , 'drop_partition_time() dropped the oldest children of tret_taptest_table');
SELECT hasnt_table(split_part(:'tret_oldest', '.', 1), split_part(:'tret_oldest', '.', 2), 'Check the oldest child of tret_taptest_table was dropped');
SELECT is_empty(format($$SELECT * FROM part_config WHERE parent_table = %L OR parent_table LIKE %L$$
        , :'tret_oldest', replace(:'tret_oldest', '_', '\_')||'\_p%')
    , 'Check drop_partition_time() removed the part_config rows of the oldest child and its sub-partition parents');
SELECT is_empty(format($$SELECT * FROM part_config_sub WHERE sub_parent = %L OR sub_parent LIKE %L$$
        , :'tret_oldest', replace(:'tret_oldest', '_', '\_')||'\_p%')
    , 'Check drop_partition_time() removed the part_config_sub rows of the oldest child and below it');

-- config_cleanup() keeps the template table while the part_config row that points to it is kept
CREATE TABLE partman_test.keepcfg_taptest_table (col1 bigint NOT NULL, col2 text)
    USING heap DISTRIBUTED BY (col1) PARTITION BY RANGE (col1);
SELECT create_parent('partman_test.keepcfg_taptest_table', 'col1', 'native', '10', p_premake := 1, p_jobmon := false);
SELECT lives_ok($$SELECT config_cleanup('partman_test.keepcfg_taptest_table', p_config_table := false)$$
    , 'config_cleanup() with p_config_table := false');
SELECT has_table('partman', 'template_partman_test_keepcfg_taptest_table'
    , 'Check config_cleanup() kept the template table of the kept part_config row');
INSERT INTO partman_test.keepcfg_taptest_table VALUES (generate_series(1,15), 'stuff');
SELECT run_maintenance('partman_test.keepcfg_taptest_table', p_jobmon := false);
SELECT has_table('partman_test', 'keepcfg_taptest_table_p20', 'Check run_maintenance() still maintains keepcfg_taptest_table');

SELECT * FROM finish();
ROLLBACK;
