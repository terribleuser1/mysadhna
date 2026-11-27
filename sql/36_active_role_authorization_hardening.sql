-- My Sadhna SQL36: enforce active-role status in every permission-tree path.
-- This is intentionally guarded against source drift: every expected fragment
-- must be found exactly before the corresponding function is replaced.
-- Apply to a staging clone and run the role permission matrix before production.

BEGIN;

DO $hardening$
DECLARE
  fn record;
  v_definition text;
  v_old text;
  v_new text;
  v_idx integer;
BEGIN
  FOR fn IN
    SELECT signature,
           array_agg(old_fragment ORDER BY ordinal) AS old_fragments,
           array_agg(new_fragment ORDER BY ordinal) AS new_fragments
    FROM (VALUES
      -- Devotee visibility: active role on root assignment and every descendant.
      (2, 'public.my_sadhna_can_access_devotee(uuid,text)',
       E'FROM public.devotee_role_assignments a\n      JOIN public.app_role_permissions rp',
       E'FROM public.devotee_role_assignments a\n      JOIN public.app_roles active_role\n        ON active_role.role_code = a.role_code AND active_role.is_active = true\n      JOIN public.app_role_permissions rp'),
      (3, 'public.my_sadhna_can_access_devotee(uuid,text)',
       E'JOIN assignment_branch parent ON child.supervisor_assignment_id = parent.id\n      WHERE child.is_active = true',
       E'JOIN assignment_branch parent ON child.supervisor_assignment_id = parent.id\n      JOIN public.app_roles child_role\n        ON child_role.role_code = child.role_code AND child_role.is_active = true\n      WHERE child.is_active = true'),

      -- Geography-scoped permission: active role on root and descendant nodes.
      (4, 'public.my_sadhna_has_geography_scope(uuid,text)',
       E'FROM public.devotee_role_assignments a\n      JOIN public.app_role_permissions rp',
       E'FROM public.devotee_role_assignments a\n      JOIN public.app_roles active_role\n        ON active_role.role_code = a.role_code AND active_role.is_active = true\n      JOIN public.app_role_permissions rp'),
      (5, 'public.my_sadhna_has_geography_scope(uuid,text)',
       E'JOIN assignment_branch parent ON child.supervisor_assignment_id = parent.id\n      WHERE child.is_active = true',
       E'JOIN assignment_branch parent ON child.supervisor_assignment_id = parent.id\n      JOIN public.app_roles child_role\n        ON child_role.role_code = child.role_code AND child_role.is_active = true\n      WHERE child.is_active = true'),

      -- Resolve reporting parent only through active role definitions.
      (6, 'public.my_sadhna_resolve_reporting_parent(uuid)',
       E'FROM public.devotee_role_assignments a\n    JOIN public.app_role_permissions rp',
       E'FROM public.devotee_role_assignments a\n    JOIN public.app_roles root_role\n      ON root_role.role_code = a.role_code AND root_role.is_active = true\n    JOIN public.app_role_permissions rp'),
      (7, 'public.my_sadhna_resolve_reporting_parent(uuid)',
       E'JOIN branch parent ON child.supervisor_assignment_id = parent.id\n    WHERE child.is_active = true',
       E'JOIN branch parent ON child.supervisor_assignment_id = parent.id\n    JOIN public.app_roles child_role\n      ON child_role.role_code = child.role_code AND child_role.is_active = true\n    WHERE child.is_active = true'),
      (8, 'public.my_sadhna_resolve_reporting_parent(uuid)',
       'JOIN public.app_roles r ON r.role_code = a.role_code AND r.role_kind = ''hierarchical''',
       'JOIN public.app_roles r ON r.role_code = a.role_code AND r.role_kind = ''hierarchical'' AND r.is_active = true'),

      -- Role assignment: active parent role and active roles throughout the branch.
      (9, 'public.my_sadhna_can_assign_role(text,uuid,uuid,uuid)',
       'JOIN public.app_roles root_role ON root_role.role_code = a.role_code',
       'JOIN public.app_roles root_role ON root_role.role_code = a.role_code AND root_role.is_active = true'),
      (10, 'public.my_sadhna_can_assign_role(text,uuid,uuid,uuid)',
       E'JOIN reporting_branch parent ON child.supervisor_assignment_id = parent.id\n        WHERE child.is_active = true',
       E'JOIN reporting_branch parent ON child.supervisor_assignment_id = parent.id\n        JOIN public.app_roles child_role ON child_role.role_code = child.role_code AND child_role.is_active = true\n        WHERE child.is_active = true'),
      (11, 'public.my_sadhna_can_assign_role(text,uuid,uuid,uuid)',
       E'JOIN public.app_roles parent_role ON parent_role.role_code = parent_assignment.role_code\n      WHERE',
       E'JOIN public.app_roles parent_role ON parent_role.role_code = parent_assignment.role_code AND parent_role.is_active = true\n      WHERE'),

      -- Announcement creation: active roles on the author branch.
      (12, 'public.my_sadhna_create_area_announcement(text,text,uuid,date,uuid)',
       E'FROM public.devotee_role_assignments a\n        JOIN public.app_role_permissions rp ON rp.role_code = a.role_code',
       E'FROM public.devotee_role_assignments a\n        JOIN public.app_roles active_role ON active_role.role_code = a.role_code AND active_role.is_active = true\n        JOIN public.app_role_permissions rp ON rp.role_code = a.role_code'),
      (13, 'public.my_sadhna_create_area_announcement(text,text,uuid,date,uuid)',
       E'JOIN sender_branch parent ON child.supervisor_assignment_id = parent.id\n        WHERE child.is_active = true',
       E'JOIN sender_branch parent ON child.supervisor_assignment_id = parent.id\n        JOIN public.app_roles child_role ON child_role.role_code = child.role_code AND child_role.is_active = true\n        WHERE child.is_active = true'),

      -- Announcement recipient/subordinate listing: active roles on all branches.
      (14, 'public.my_sadhna_list_announcement_subordinates()',
       'JOIN public.app_roles r ON r.role_code = a.role_code AND r.role_kind = ''hierarchical''',
       'JOIN public.app_roles r ON r.role_code = a.role_code AND r.role_kind = ''hierarchical'' AND r.is_active = true'),
      (15, 'public.my_sadhna_list_announcement_subordinates()',
       E'FROM public.devotee_role_assignments a\n    JOIN public.app_role_permissions rp ON rp.role_code = a.role_code',
       E'FROM public.devotee_role_assignments a\n    JOIN public.app_roles active_role ON active_role.role_code = a.role_code AND active_role.is_active = true\n    JOIN public.app_role_permissions rp ON rp.role_code = a.role_code'),
      (16, 'public.my_sadhna_list_announcement_subordinates()',
       E'JOIN sender_branch parent ON child.supervisor_assignment_id = parent.id\n    WHERE child.is_active = true',
       E'JOIN sender_branch parent ON child.supervisor_assignment_id = parent.id\n    JOIN public.app_roles child_role ON child_role.role_code = child.role_code AND child_role.is_active = true\n    WHERE child.is_active = true'),
      (17, 'public.my_sadhna_list_announcement_subordinates()',
       'JOIN public.app_roles r ON r.role_code = b.role_code AND r.role_kind = ''hierarchical''',
       'JOIN public.app_roles r ON r.role_code = b.role_code AND r.role_kind = ''hierarchical'' AND r.is_active = true')
    ) AS changes(ordinal, signature, old_fragment, new_fragment)
    GROUP BY signature
    ORDER BY signature
  LOOP
    IF to_regprocedure(fn.signature) IS NULL THEN
      RAISE EXCEPTION 'SQL36 preflight failed: missing function %', fn.signature;
    END IF;
    v_definition := pg_get_functiondef(to_regprocedure(fn.signature));
    FOR v_idx IN 1..array_length(fn.old_fragments, 1) LOOP
      v_old := fn.old_fragments[v_idx];
      v_new := fn.new_fragments[v_idx];
      IF position(v_old IN v_definition) = 0 THEN
        RAISE EXCEPTION 'SQL36 source drift in % at replacement %', fn.signature, v_idx;
      END IF;
      v_definition := replace(v_definition, v_old, v_new);
    END LOOP;
    EXECUTE v_definition;
  END LOOP;
END;
$hardening$;

COMMIT;
NOTIFY pgrst, 'reload schema';

-- Post-apply smoke assertions. Full role-matrix tests remain mandatory.
DO $verify$
DECLARE
  fn text;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'public.my_sadhna_has_permission(text)',
    'public.my_sadhna_can_access_devotee(uuid,text)',
    'public.my_sadhna_has_geography_scope(uuid,text)',
    'public.my_sadhna_resolve_reporting_parent(uuid)',
    'public.my_sadhna_can_assign_role(text,uuid,uuid,uuid)',
    'public.my_sadhna_create_area_announcement(text,text,uuid,date,uuid)',
    'public.my_sadhna_list_announcement_subordinates()'
  ] LOOP
    IF position('is_active = true' IN pg_get_functiondef(to_regprocedure(fn))) = 0 THEN
      RAISE EXCEPTION 'SQL36 verification failed: active-role predicate absent in %', fn;
    END IF;
  END LOOP;
END;
$verify$;
