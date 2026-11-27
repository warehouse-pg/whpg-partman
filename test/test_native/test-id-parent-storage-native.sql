-- ########## WHPG: CHILD TABLES INHERIT THE PARENT'S STORAGE ##########
-- Child tables and the default partition must get the parent's access method, reloptions and
-- column encodings: AO column (with a column-level ENCODING that differs from the table-level one),
-- AO row and heap parents; children made by create_parent(), by run_maintenance(), and by native
-- sub-partitioning; id and time partitioning. pg_partman's own template table must get the parent's
-- storage too, and template table reloptions must only be applied to children of the same access method.

\set ON_ERROR_ROLLBACK 1
\set ON_ERROR_STOP true

BEGIN;
SELECT set_config('search_path','partman, public',false);

SELECT plan(34);
CREATE SCHEMA partman_test;

CREATE TABLE partman_test.aoco_taptest_table (
    col1 bigint NOT NULL
    , col2 text ENCODING (compresstype=zlib, compresslevel=1)
    , col3 timestamptz NOT NULL DEFAULT now())
WITH (appendoptimized=true, orientation=column, compresstype=zstd, compresslevel=5)
DISTRIBUTED BY (col1)
PARTITION BY RANGE (col1);

CREATE TABLE partman_test.aoco_time_taptest_table (
    col1 bigint NOT NULL
    , col2 text ENCODING (compresstype=zlib, compresslevel=1)
    , col3 timestamptz NOT NULL DEFAULT now())
WITH (appendoptimized=true, orientation=column, compresstype=zstd, compresslevel=5)
DISTRIBUTED BY (col1)
PARTITION BY RANGE (col3);

CREATE TABLE partman_test.aorow_taptest_table (
    col1 bigint NOT NULL
    , col2 text
    , col3 timestamptz NOT NULL DEFAULT now())
WITH (appendoptimized=true, compresstype=zlib, compresslevel=3)
DISTRIBUTED BY (col1)
PARTITION BY RANGE (col1);

CREATE TABLE partman_test.aorow_template_taptest_table (
    col1 bigint NOT NULL
    , col2 text)
WITH (appendoptimized=true, compresstype=zlib, compresslevel=3)
DISTRIBUTED BY (col1)
PARTITION BY RANGE (col1);

-- USING heap so the test does not depend on default_table_access_method / gp_default_storage_options
CREATE TABLE partman_test.heap_taptest_table (
    col1 bigint NOT NULL
    , col2 text)
USING heap
DISTRIBUTED BY (col1)
PARTITION BY RANGE (col1);

-- Pre-created heap template tables, so the template reloption checks below do not depend on default_table_access_method
CREATE TABLE partman_test.template_aoco_taptest_table (LIKE partman_test.aoco_taptest_table) USING heap;
CREATE TABLE partman_test.template_heap_taptest_table (LIKE partman_test.heap_taptest_table) USING heap;

SELECT create_parent('partman_test.aoco_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false
    , p_template_table := 'partman_test.template_aoco_taptest_table');
SELECT create_parent('partman_test.aoco_time_taptest_table', 'col3', 'native', 'daily', p_premake := 2, p_jobmon := false);
SELECT create_parent('partman_test.aorow_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false);
SELECT create_parent('partman_test.aorow_template_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false);
SELECT create_parent('partman_test.heap_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false
    , p_template_table := 'partman_test.template_heap_taptest_table');

-- AO column parent
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", a.amname::text COLLATE "default"
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_am a ON a.oid = c.relam
      WHERE i.inhparent = 'partman_test.aoco_taptest_table'::regclass ORDER BY 1$$
    , $$VALUES ('aoco_taptest_table_default', 'ao_column'), ('aoco_taptest_table_p0', 'ao_column')
             , ('aoco_taptest_table_p10', 'ao_column'), ('aoco_taptest_table_p20', 'ao_column')$$
    , 'Check that aoco_taptest_table children inherited the ao_column access method');
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", c.reloptions @> ARRAY['compresstype=zstd', 'compresslevel=5']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
      WHERE i.inhparent = 'partman_test.aoco_taptest_table'::regclass ORDER BY 1$$
    , $$VALUES ('aoco_taptest_table_default', true), ('aoco_taptest_table_p0', true)
             , ('aoco_taptest_table_p10', true), ('aoco_taptest_table_p20', true)$$
    , 'Check that aoco_taptest_table children inherited the reloptions');
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", e.attoptions @> ARRAY['compresstype=zstd', 'compresslevel=5']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
      JOIN pg_attribute_encoding e ON e.attrelid = c.oid AND e.attnum = 1
      WHERE i.inhparent = 'partman_test.aoco_taptest_table'::regclass ORDER BY 1$$
    , $$VALUES ('aoco_taptest_table_default', true), ('aoco_taptest_table_p0', true)
             , ('aoco_taptest_table_p10', true), ('aoco_taptest_table_p20', true)$$
    , 'Check that aoco_taptest_table children inherited the table-level encoding on col1');
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", e.attoptions @> ARRAY['compresstype=zlib', 'compresslevel=1']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
      JOIN pg_attribute_encoding e ON e.attrelid = c.oid AND e.attnum = 2
      WHERE i.inhparent = 'partman_test.aoco_taptest_table'::regclass ORDER BY 1$$
    , $$VALUES ('aoco_taptest_table_default', true), ('aoco_taptest_table_p0', true)
             , ('aoco_taptest_table_p10', true), ('aoco_taptest_table_p20', true)$$
    , 'Check that aoco_taptest_table children inherited the column-level encoding on col2');

-- Children made later by run_maintenance(), with a heap-only reloption on the template table
ALTER TABLE partman_test.template_aoco_taptest_table SET (fillfactor=70);
ALTER TABLE partman_test.template_heap_taptest_table SET (fillfactor=70);

INSERT INTO partman_test.aoco_taptest_table (col1, col2) VALUES (generate_series(1, 25), 'stuff');
SELECT lives_ok($$SELECT run_maintenance('partman_test.aoco_taptest_table', p_jobmon := false)$$
    , 'Check that run_maintenance() works when the template table of an append-optimized parent has a heap-only reloption');

SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", a.amname::text COLLATE "default", c.reloptions @> ARRAY['compresstype=zstd', 'compresslevel=5']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_am a ON a.oid = c.relam
      WHERE i.inhparent = 'partman_test.aoco_taptest_table'::regclass
      AND c.relname IN ('aoco_taptest_table_p30', 'aoco_taptest_table_p40') ORDER BY 1$$
    , $$VALUES ('aoco_taptest_table_p30', 'ao_column', true), ('aoco_taptest_table_p40', 'ao_column', true)$$
    , 'Check that children made by run_maintenance() inherited the ao_column access method and reloptions');
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", e.attoptions @> ARRAY['compresstype=zlib', 'compresslevel=1']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
      JOIN pg_attribute_encoding e ON e.attrelid = c.oid AND e.attnum = 2
      WHERE i.inhparent = 'partman_test.aoco_taptest_table'::regclass
      AND c.relname IN ('aoco_taptest_table_p30', 'aoco_taptest_table_p40') ORDER BY 1$$
    , $$VALUES ('aoco_taptest_table_p30', true), ('aoco_taptest_table_p40', true)$$
    , 'Check that children made by run_maintenance() inherited the column-level encoding on col2');
SELECT results_eq('SELECT count(*)::int FROM partman_test.aoco_taptest_table', ARRAY[25], 'Check count from aoco_taptest_table');
SELECT is_empty('SELECT * FROM partman_test.aoco_taptest_table_default', 'Check that aoco_taptest_table_default is empty');

-- AO column parent partitioned by time, then sub-partitioned by id
SELECT is(
    (SELECT count(*)::int
     FROM part_config p
     JOIN pg_class c ON c.oid = p.template_table::regclass
     JOIN pg_attribute_encoding e ON e.attrelid = c.oid AND e.attnum = 2
     WHERE p.parent_table = 'partman_test.aoco_time_taptest_table'
     AND c.relam = (SELECT oid FROM pg_am WHERE amname = 'ao_column')
     AND c.reloptions @> ARRAY['compresstype=zstd', 'compresslevel=5']
     AND e.attoptions @> ARRAY['compresstype=zlib', 'compresslevel=1'])
    , 1
    , 'Check that the template table of aoco_time_taptest_table got the ao_column access method, reloptions and column encoding');
SELECT cmp_ok(
    (SELECT count(*)::int FROM pg_inherits i WHERE i.inhparent = 'partman_test.aoco_time_taptest_table'::regclass)
    , '>', 1
    , 'Check that aoco_time_taptest_table has children');
SELECT is(
    (SELECT count(*)::int
     FROM pg_inherits i
     JOIN pg_class c ON c.oid = i.inhrelid
     JOIN pg_attribute_encoding e ON e.attrelid = c.oid AND e.attnum = 2
     WHERE i.inhparent = 'partman_test.aoco_time_taptest_table'::regclass
     AND (c.relam <> (SELECT oid FROM pg_am WHERE amname = 'ao_column')
          OR NOT c.reloptions @> ARRAY['compresstype=zstd', 'compresslevel=5']
          OR NOT e.attoptions @> ARRAY['compresstype=zlib', 'compresslevel=1']))
    , 0
    , 'Check that every aoco_time_taptest_table child inherited the ao_column access method, reloptions and column encoding');

SELECT create_sub_parent('partman_test.aoco_time_taptest_table', 'col1', 'native', '10', p_native_check := 'yes', p_premake := 2, p_jobmon := false);

SELECT is(
    (SELECT count(*)::int
     FROM pg_inherits i
     JOIN pg_class c ON c.oid = i.inhrelid
     JOIN pg_attribute_encoding e ON e.attrelid = c.oid AND e.attnum = 2
     WHERE i.inhparent = 'partman_test.aoco_time_taptest_table'::regclass
     AND c.relkind = 'p'
     AND c.relam = (SELECT oid FROM pg_am WHERE amname = 'ao_column')
     AND e.attoptions @> ARRAY['compresstype=zlib', 'compresslevel=1'])
    , (SELECT count(*)::int FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
       WHERE i.inhparent = 'partman_test.aoco_time_taptest_table'::regclass AND c.relname <> 'aoco_time_taptest_table_default')
    , 'Check that every aoco_time_taptest_table sub-parent is ao_column with the column-level encoding');
SELECT cmp_ok(
    (SELECT count(*)::int FROM pg_partition_tree('partman_test.aoco_time_taptest_table'::regclass) t WHERE t.level = 2 AND t.isleaf)
    , '>', 0
    , 'Check that aoco_time_taptest_table has sub-partition children');
SELECT is(
    (SELECT count(*)::int
     FROM pg_partition_tree('partman_test.aoco_time_taptest_table'::regclass) t
     JOIN pg_class c ON c.oid = t.relid
     LEFT JOIN pg_attribute_encoding e ON e.attrelid = c.oid AND e.attnum = 2
     WHERE t.isleaf
     AND (c.relam <> (SELECT oid FROM pg_am WHERE amname = 'ao_column')
          OR NOT c.reloptions @> ARRAY['compresstype=zstd', 'compresslevel=5']
          OR e.attoptions IS NULL
          OR NOT e.attoptions @> ARRAY['compresstype=zlib', 'compresslevel=1']))
    , 0
    , 'Check that every aoco_time_taptest_table leaf partition inherited the ao_column access method, reloptions and column encoding');

-- AO row parent
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", a.amname::text COLLATE "default", c.reloptions @> ARRAY['compresstype=zlib', 'compresslevel=3']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_am a ON a.oid = c.relam
      WHERE i.inhparent = 'partman_test.aorow_taptest_table'::regclass ORDER BY 1$$
    , $$VALUES ('aorow_taptest_table_default', 'ao_row', true), ('aorow_taptest_table_p0', 'ao_row', true)
             , ('aorow_taptest_table_p10', 'ao_row', true), ('aorow_taptest_table_p20', 'ao_row', true)$$
    , 'Check that aorow_taptest_table children inherited the ao_row access method and reloptions');

-- Native sub-partitioning of the AO row parent: sub-parents and their children
SELECT create_sub_parent('partman_test.aorow_taptest_table', 'col3', 'native', 'daily', p_native_check := 'yes', p_premake := 2, p_jobmon := false);

SELECT is_partitioned('partman_test', 'aorow_taptest_table_p0', 'Check aorow_taptest_table_p0 is natively partitioned');
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", a.amname::text COLLATE "default"
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_am a ON a.oid = c.relam
      WHERE i.inhparent = 'partman_test.aorow_taptest_table'::regclass AND c.relkind = 'p' ORDER BY 1$$
    , $$VALUES ('aorow_taptest_table_p0', 'ao_row'), ('aorow_taptest_table_p10', 'ao_row')
             , ('aorow_taptest_table_p20', 'ao_row')$$
    , 'Check that aorow_taptest_table sub-parents inherited the ao_row access method');
SELECT cmp_ok(
    (SELECT count(*)::int FROM pg_partition_tree('partman_test.aorow_taptest_table'::regclass) t WHERE t.level = 2 AND t.isleaf)
    , '>', 0
    , 'Check that aorow_taptest_table has sub-partition children');
SELECT is(
    (SELECT count(*)::int
     FROM pg_partition_tree('partman_test.aorow_taptest_table'::regclass) t
     JOIN pg_class c ON c.oid = t.relid
     WHERE t.isleaf
     AND (c.relam <> (SELECT oid FROM pg_am WHERE amname = 'ao_row') OR NOT c.reloptions @> ARRAY['compresstype=zlib', 'compresslevel=3']))
    , 0
    , 'Check that every aorow_taptest_table leaf partition inherited the ao_row access method and reloptions');

-- AO row parent with pg_partman's own template table: reloptions set on the template are applied to new children
SELECT is(
    (SELECT a.amname::text || ' ' || (c.reloptions @> ARRAY['compresstype=zlib', 'compresslevel=3'])::text
     FROM part_config p JOIN pg_class c ON c.oid = p.template_table::regclass JOIN pg_am a ON a.oid = c.relam
     WHERE p.parent_table = 'partman_test.aorow_template_taptest_table')
    , 'ao_row true'
    , 'Check that the template table of aorow_template_taptest_table got the ao_row access method and reloptions');

SELECT format('ALTER TABLE %s SET (compresslevel=7)', template_table) AS alter_template
FROM part_config WHERE parent_table = 'partman_test.aorow_template_taptest_table' \gset
:alter_template;
INSERT INTO partman_test.aorow_template_taptest_table (col1, col2) VALUES (generate_series(1, 25), 'stuff');
SELECT run_maintenance('partman_test.aorow_template_taptest_table', p_jobmon := false);

SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", a.amname::text COLLATE "default"
        , c.reloptions @> ARRAY['compresstype=zlib', 'compresslevel=7'] AND NOT c.reloptions @> ARRAY['compresslevel=3']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_am a ON a.oid = c.relam
      WHERE i.inhparent = 'partman_test.aorow_template_taptest_table'::regclass
      AND c.relname IN ('aorow_template_taptest_table_p30', 'aorow_template_taptest_table_p40') ORDER BY 1$$
    , $$VALUES ('aorow_template_taptest_table_p30', 'ao_row', true), ('aorow_template_taptest_table_p40', 'ao_row', true)$$
    , 'Check that ao_row children made by run_maintenance() got the template table''s reloptions');
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", c.reloptions @> ARRAY['compresstype=zlib', 'compresslevel=3']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
      WHERE i.inhparent = 'partman_test.aorow_template_taptest_table'::regclass
      AND c.relname IN ('aorow_template_taptest_table_p0', 'aorow_template_taptest_table_default') ORDER BY 1$$
    , $$VALUES ('aorow_template_taptest_table_default', true), ('aorow_template_taptest_table_p0', true)$$
    , 'Check that existing aorow_template_taptest_table children kept their reloptions');

-- AO column parent with pg_partman's own template table: an option set on the template also reaches the
-- column encodings of new children, except for columns with their own ENCODING
CREATE TABLE partman_test.aoco_template_taptest_table (
    col1 bigint NOT NULL
    , col2 text ENCODING (compresstype=zlib, compresslevel=1))
WITH (appendoptimized=true, orientation=column, compresstype=zstd, compresslevel=5)
DISTRIBUTED BY (col1)
PARTITION BY RANGE (col1);
SELECT create_parent('partman_test.aoco_template_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false);

SELECT format('ALTER TABLE %s SET (compresslevel=9)', template_table) AS alter_template
FROM part_config WHERE parent_table = 'partman_test.aoco_template_taptest_table' \gset
:alter_template;
INSERT INTO partman_test.aoco_template_taptest_table (col1, col2) VALUES (generate_series(1, 25), 'stuff');
SELECT run_maintenance('partman_test.aoco_template_taptest_table', p_jobmon := false);

SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", c.reloptions @> ARRAY['compresstype=zstd', 'compresslevel=9']
        , e.attoptions @> ARRAY['compresstype=zstd', 'compresslevel=9']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
      JOIN pg_attribute_encoding e ON e.attrelid = c.oid AND e.attnum = 1
      WHERE i.inhparent = 'partman_test.aoco_template_taptest_table'::regclass
      AND c.relname IN ('aoco_template_taptest_table_p30', 'aoco_template_taptest_table_p40') ORDER BY 1$$
    , $$VALUES ('aoco_template_taptest_table_p30', true, true), ('aoco_template_taptest_table_p40', true, true)$$
    , 'Check that ao_column children made by run_maintenance() got the template table''s reloptions in the reloptions and the col1 encoding');
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", e.attoptions @> ARRAY['compresstype=zlib', 'compresslevel=1']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid
      JOIN pg_attribute_encoding e ON e.attrelid = c.oid AND e.attnum = 2
      WHERE i.inhparent = 'partman_test.aoco_template_taptest_table'::regclass
      AND c.relname IN ('aoco_template_taptest_table_p30', 'aoco_template_taptest_table_p40') ORDER BY 1$$
    , $$VALUES ('aoco_template_taptest_table_p30', true), ('aoco_template_taptest_table_p40', true)$$
    , 'Check that ao_column children made by run_maintenance() kept the column-level encoding on col2');

-- Heap parent: children stay heap, and still get the template table's reloptions
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", a.amname::text COLLATE "default", c.reloptions IS NULL
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_am a ON a.oid = c.relam
      WHERE i.inhparent = 'partman_test.heap_taptest_table'::regclass ORDER BY 1$$
    , $$VALUES ('heap_taptest_table_default', 'heap', true), ('heap_taptest_table_p0', 'heap', true)
             , ('heap_taptest_table_p10', 'heap', true), ('heap_taptest_table_p20', 'heap', true)$$
    , 'Check that heap_taptest_table children stay heap');
SELECT is_empty(
    $$SELECT 1 FROM pg_inherits i JOIN pg_attribute_encoding e ON e.attrelid = i.inhrelid
      WHERE i.inhparent = 'partman_test.heap_taptest_table'::regclass$$
    , 'Check that heap_taptest_table children have no column encodings');

INSERT INTO partman_test.heap_taptest_table (col1, col2) VALUES (generate_series(1, 25), 'stuff');
SELECT run_maintenance('partman_test.heap_taptest_table', p_jobmon := false);

SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", a.amname::text COLLATE "default", c.reloptions = ARRAY['fillfactor=70']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_am a ON a.oid = c.relam
      WHERE i.inhparent = 'partman_test.heap_taptest_table'::regclass
      AND c.relname IN ('heap_taptest_table_p30', 'heap_taptest_table_p40') ORDER BY 1$$
    , $$VALUES ('heap_taptest_table_p30', 'heap', true), ('heap_taptest_table_p40', 'heap', true)$$
    , 'Check that heap children made by run_maintenance() got the template table''s reloptions');

-- Heap parent created while default_table_access_method is append-optimized: pg_partman's own template
-- table still gets the parent's heap access method
SET default_table_access_method = ao_column;
CREATE TABLE partman_test.heap_aodefault_taptest_table (
    col1 bigint NOT NULL
    , col2 text)
USING heap
DISTRIBUTED BY (col1)
PARTITION BY RANGE (col1);
SELECT create_parent('partman_test.heap_aodefault_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false);
RESET default_table_access_method;

SELECT is(
    (SELECT a.amname::text FROM part_config p JOIN pg_class c ON c.oid = p.template_table::regclass JOIN pg_am a ON a.oid = c.relam
     WHERE p.parent_table = 'partman_test.heap_aodefault_taptest_table')
    , 'heap'
    , 'Check that the template table of heap_aodefault_taptest_table is heap');
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", a.amname::text COLLATE "default", c.reloptions IS NULL
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_am a ON a.oid = c.relam
      WHERE i.inhparent = 'partman_test.heap_aodefault_taptest_table'::regclass ORDER BY 1$$
    , $$VALUES ('heap_aodefault_taptest_table_default', 'heap', true), ('heap_aodefault_taptest_table_p0', 'heap', true)
             , ('heap_aodefault_taptest_table_p10', 'heap', true), ('heap_aodefault_taptest_table_p20', 'heap', true)$$
    , 'Check that heap_aodefault_taptest_table children stay heap');

-- Heap parent with an append-optimized template table, as an older version created while
-- default_table_access_method was append-optimized: its reloptions must not be applied to the heap children
CREATE TABLE partman_test.heap_aotemplate_taptest_table (
    col1 bigint NOT NULL
    , col2 text)
USING heap
DISTRIBUTED BY (col1)
PARTITION BY RANGE (col1);
CREATE TABLE partman_test.template_heap_aotemplate_taptest_table (LIKE partman_test.heap_aotemplate_taptest_table)
USING ao_column WITH (compresstype=zstd, compresslevel=5);
SELECT lives_ok($$SELECT create_parent('partman_test.heap_aotemplate_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false
    , p_template_table := 'partman_test.template_heap_aotemplate_taptest_table')$$
    , 'Check that create_parent() works for a heap parent whose template table is append-optimized');
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", a.amname::text COLLATE "default", c.reloptions IS NULL
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_am a ON a.oid = c.relam
      WHERE i.inhparent = 'partman_test.heap_aotemplate_taptest_table'::regclass ORDER BY 1$$
    , $$VALUES ('heap_aotemplate_taptest_table_default', 'heap', true), ('heap_aotemplate_taptest_table_p0', 'heap', true)
             , ('heap_aotemplate_taptest_table_p10', 'heap', true), ('heap_aotemplate_taptest_table_p20', 'heap', true)$$
    , 'Check that heap_aotemplate_taptest_table children stay heap without the template table''s reloptions');

-- AO row parent with an AO row template table whose reloptions are only valid together, as an older version
-- created while default_table_access_method was ao_row: they are applied in one statement
CREATE TABLE partman_test.aorow_oldtemplate_taptest_table (
    col1 bigint NOT NULL
    , col2 text)
WITH (appendoptimized=true, compresstype=zlib, compresslevel=3)
DISTRIBUTED BY (col1)
PARTITION BY RANGE (col1);
CREATE TABLE partman_test.template_aorow_oldtemplate_taptest_table (LIKE partman_test.aorow_oldtemplate_taptest_table)
USING ao_row WITH (compresslevel=0, compresstype=none);
SELECT lives_ok($$SELECT create_parent('partman_test.aorow_oldtemplate_taptest_table', 'col1', 'native', '10', p_premake := 2, p_jobmon := false
    , p_template_table := 'partman_test.template_aorow_oldtemplate_taptest_table')$$
    , 'Check that create_parent() works when the template table sets compresstype=none and compresslevel=0');
SELECT results_eq(
    $$SELECT c.relname::text COLLATE "default", a.amname::text COLLATE "default", c.reloptions @> ARRAY['compresstype=none', 'compresslevel=0']
      FROM pg_inherits i JOIN pg_class c ON c.oid = i.inhrelid JOIN pg_am a ON a.oid = c.relam
      WHERE i.inhparent = 'partman_test.aorow_oldtemplate_taptest_table'::regclass AND c.relname <> 'aorow_oldtemplate_taptest_table_default' ORDER BY 1$$
    , $$VALUES ('aorow_oldtemplate_taptest_table_p0', 'ao_row', true), ('aorow_oldtemplate_taptest_table_p10', 'ao_row', true)
             , ('aorow_oldtemplate_taptest_table_p20', 'ao_row', true)$$
    , 'Check that aorow_oldtemplate_taptest_table children got the template table''s reloptions');

SELECT * FROM finish();
ROLLBACK;
