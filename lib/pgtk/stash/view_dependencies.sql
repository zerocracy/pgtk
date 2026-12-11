-- SPDX-FileCopyrightText: Copyright (c) 2019-2026 Yegor Bugayenko
-- SPDX-License-Identifier: MIT

SELECT view.relname AS child, source.relname AS parent
FROM pg_catalog.pg_rewrite rule
JOIN pg_catalog.pg_class view ON view.oid = rule.ev_class
JOIN pg_catalog.pg_namespace ns ON ns.oid = view.relnamespace
JOIN pg_catalog.pg_depend dep ON dep.objid = rule.oid
  AND dep.classid = 'pg_catalog.pg_rewrite'::regclass
  AND dep.refclassid = 'pg_catalog.pg_class'::regclass
JOIN pg_catalog.pg_class source ON source.oid = dep.refobjid
WHERE view.relkind = 'v' AND rule.rulename = '_RETURN'
  AND source.oid <> view.oid
  AND ns.nspname NOT IN ('pg_catalog', 'information_schema')
