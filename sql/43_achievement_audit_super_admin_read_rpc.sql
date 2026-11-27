-- Already deployed to Supabase project mtduhncyvcmzgekekieq.
-- Kept in source control so the Achievement Studio audit read API is versioned.
create or replace function public.my_sadhna_admin_list_achievement_audit(p_limit integer default 100)
returns table (
  id uuid,
  action text,
  created_at timestamptz,
  actor_user_id uuid,
  devotee_id uuid,
  achievement_id uuid,
  award_id uuid,
  details jsonb
)
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if not public.my_sadhna_is_super_admin() then
    raise exception 'Super Admin access required' using errcode = '42501';
  end if;

  return query
  select
    a.id,
    a.action,
    a.created_at,
    a.actor_user_id,
    a.devotee_id,
    a.achievement_id,
    a.award_id,
    a.details
  from public.my_sadhna_achievement_audit a
  order by a.created_at desc, a.id desc
  limit greatest(1, least(coalesce(p_limit, 100), 300));
end;
$function$;

revoke all on function public.my_sadhna_admin_list_achievement_audit(integer) from public, anon;
grant execute on function public.my_sadhna_admin_list_achievement_audit(integer) to authenticated;
