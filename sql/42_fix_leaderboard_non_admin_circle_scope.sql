-- Deployed live on 2026-11-23 via Supabase migration:
-- fix_leaderboard_non_admin_circle_scope
-- Keep this file in the repository as the local migration record.
CREATE OR REPLACE FUNCTION public.my_sadhna_get_leaderboard_page(
  p_period_type text,
  p_preacher_id uuid DEFAULT NULL::uuid,
  p_limit integer DEFAULT 20,
  p_offset integer DEFAULT 0
)
RETURNS TABLE(
  rank bigint, devotee_id uuid, user_id uuid, devotee_name text,
  preacher_id uuid, preacher_title text, diksha_guru_suffix text,
  total_sp numeric, total_rounds bigint, is_current_user boolean,
  avatar_badge text, total_count bigint
)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_period_start date;
  v_current_devotee_id uuid;
  v_current_circle_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required.' using errcode = '42501';
  end if;
  if p_period_type not in ('weekly', 'monthly') then
    raise exception 'Period must be weekly or monthly.' using errcode = '22023';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 100
     or p_offset is null or p_offset < 0 or p_offset > 100000 then
    raise exception 'Invalid pagination parameters.' using errcode = '22023';
  end if;
  select p.devotee_id, d.preacher_circle_id
    into v_current_devotee_id, v_current_circle_id
  from public.profiles p
  left join public.devotees d on d.id = p.devotee_id
  where p.id = auth.uid();

  -- Non-admin requests are always constrained to their own assigned circle.
  -- NULL can no longer be used to request a global leaderboard.
  if not public.my_sadhna_is_admin() then
    if v_current_circle_id is null then return; end if;
    if p_preacher_id is not null
       and p_preacher_id is distinct from v_current_circle_id then
      raise exception 'You may only view your own preacher circle leaderboard.'
        using errcode = '42501';
    end if;
    p_preacher_id := v_current_circle_id;
  end if;

  if p_period_type = 'weekly' then
    v_period_start := date_trunc('week', v_today::timestamp)::date;
  else
    v_period_start := date_trunc('month', v_today::timestamp)::date;
  end if;
  return query
  with eligible as (
    select d.id as devotee_id, d.account_user_id, d.full_name,
           d.preacher_circle_id, d.avatar_badge, d.hide_name_on_leaderboard,
           d.hide_photo_on_leaderboard,
           d.hide_diksha_guru_suffix_on_leaderboard, d.diksha_guru_id
    from public.devotees d
    where d.is_active = true and d.is_approved = true
      and exists (
        select 1 from public.devotee_role_assignments dra
        join public.app_roles ar on ar.role_code = dra.role_code and ar.is_active = true
        where dra.devotee_id = d.id and dra.role_code = 'devotee'
          and dra.is_active = true and dra.starts_on <= v_today
          and (dra.ends_on is null or dra.ends_on >= v_today)
      )
      and (p_preacher_id is null or d.preacher_circle_id = p_preacher_id)
  ),
  totals as (
    select e.devotee_id, e.account_user_id, e.full_name, e.preacher_circle_id,
           e.avatar_badge, e.hide_name_on_leaderboard, e.hide_photo_on_leaderboard,
           e.hide_diksha_guru_suffix_on_leaderboard, e.diksha_guru_id,
           coalesce(sum(se.calculated_score), 0)::numeric as total_sp,
           coalesce(sum(se.chanting_rounds), 0)::bigint as total_rounds
    from eligible e join public.sadhana_entries se
      on se.devotee_id = e.devotee_id
     and se.entry_date >= v_period_start and se.entry_date <= v_today
    group by e.devotee_id, e.account_user_id, e.full_name, e.preacher_circle_id,
             e.avatar_badge, e.hide_name_on_leaderboard, e.hide_photo_on_leaderboard,
             e.hide_diksha_guru_suffix_on_leaderboard, e.diksha_guru_id
  ),
  ranked as (
    select row_number() over (
             order by t.total_sp desc, t.total_rounds desc, t.devotee_id asc
           )::bigint as rank, t.*, count(*) over ()::bigint as total_count
    from totals t
  )
  select r.rank, r.devotee_id,
         case when r.hide_photo_on_leaderboard
                   and r.devotee_id <> coalesce(v_current_devotee_id, '00000000-0000-0000-0000-000000000000'::uuid)
              then null else r.account_user_id end as user_id,
         case when r.hide_name_on_leaderboard
                   and r.devotee_id <> coalesce(v_current_devotee_id, '00000000-0000-0000-0000-000000000000'::uuid)
              then 'Anonymous Devotee' else r.full_name end as devotee_name,
         pr.id as preacher_id, pr.display_title::text as preacher_title,
         case when r.hide_diksha_guru_suffix_on_leaderboard
                   and r.devotee_id <> coalesce(v_current_devotee_id, '00000000-0000-0000-0000-000000000000'::uuid)
              then null else dg.display_suffix end as diksha_guru_suffix,
         r.total_sp, r.total_rounds, (r.devotee_id = v_current_devotee_id) as is_current_user,
         case when r.hide_photo_on_leaderboard
                   and r.devotee_id <> coalesce(v_current_devotee_id, '00000000-0000-0000-0000-000000000000'::uuid)
              then null else r.avatar_badge end as avatar_badge,
         r.total_count
  from ranked r
  left join public.preachers pr on pr.id = r.preacher_circle_id
  left join public.diksha_gurus dg on dg.id = r.diksha_guru_id
  order by r.rank limit p_limit offset p_offset;
end;
$function$;
REVOKE ALL ON FUNCTION public.my_sadhna_get_leaderboard_page(text, uuid, integer, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.my_sadhna_get_leaderboard_page(text, uuid, integer, integer) FROM anon;
GRANT EXECUTE ON FUNCTION public.my_sadhna_get_leaderboard_page(text, uuid, integer, integer) TO authenticated;
