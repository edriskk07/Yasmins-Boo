-- Update 6: Skip time test tool for Edris's panel.
-- Paste into Supabase > SQL Editor > New query > Run.

create or replace function public.dev_skip(p_minutes int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r bigint := public.dev_check(); iv interval; d int;
begin
  -- Fast-forward by moving every clock in this life back, then let the catch-up replay the gap.
  iv := make_interval(mins => greatest(1, least(coalesce(p_minutes, 60), 4320)));
  d := public.et_date(now()) - public.et_date(now() - iv);   -- midnights crossed
  update public.runs set started_at = started_at - iv where id = r;
  update public.game_state set
    last_tick = last_tick - iv,
    poisoned_until = poisoned_until - iv, vitals_paused_until = vitals_paused_until - iv,
    fun_locked_until = fun_locked_until - iv, awake_until = awake_until - iv, enrolled_until = enrolled_until - iv,
    bills_paid_through = bills_paid_through - d, plant_watered_on = plant_watered_on - d, cat_fed_on = cat_fed_on - d
  where run_id = r;
  update public.activities set started_at = started_at - iv, ends_at = ends_at - iv where run_id = r and not done;
  update public.inventory set bought_at = bought_at - iv, spoils_at = spoils_at - iv where run_id = r;
  update public.cravings set posted_at = posted_at - iv, expires_at = expires_at - iv where run_id = r;
  update public.moods set set_at = set_at - iv, expires_at = expires_at - iv where expires_at > now();
  update public.daily_counts set day = day - d where run_id = r and d > 0;
  perform public.add_log(r, 'edris', 'Test tool: skipped ahead ' ||
    case when p_minutes >= 1440 then (p_minutes / 1440) || ' day(s)' when p_minutes >= 60 then (p_minutes / 60) || 'h' else p_minutes || ' min' end);
  return public.get_state();
end $$;

revoke execute on function public.dev_skip(int) from public, anon;
grant execute on function public.dev_skip(int) to authenticated;
notify pgrst, 'reload schema';
