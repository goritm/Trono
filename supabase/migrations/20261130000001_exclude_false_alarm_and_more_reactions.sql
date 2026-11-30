-- Trono v2.8.6 migration:
-- 1. Exclude false_alarm logs from public.shared_logs (informational only, never shared with friends)
-- 2. Expand allowed emoji reactions on public.log_reactions
-- 3. Add a 90-second grace window (via pg_cron) before dispatching friend_throne pushes
--    so users can Undo, switch to False alarm, backdate, or edit details before friends are notified.

-- 1. Update private.sync_shared_log() trigger function to skip false_alarm
create or replace function private.sync_shared_log()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    delete from public.shared_logs where log_id = old.id;
    return old;
  end if;

  if new.deleted_at is not null
     or new.share_level = 'private'
     or new.type = 'false_alarm' then
    delete from public.shared_logs where log_id = new.id;
    return new;
  end if;

  if new.share_level = 'summary_only' then
    insert into public.shared_logs (
      log_id, user_id, type, "timestamp", location_kind, share_level,
      bristol_type, size, effort, duration_seconds, color, tags, note, place_label, updated_at
    )
    values (
      new.id, new.user_id, new.type, new."timestamp", new.location_kind, 'summary_only',
      null, null, null, null, null, '{}', null, null, new.updated_at
    )
    on conflict (log_id) do update set
      type = excluded.type,
      "timestamp" = excluded."timestamp",
      location_kind = excluded.location_kind,
      share_level = 'summary_only',
      bristol_type = null,
      size = null,
      effort = null,
      duration_seconds = null,
      color = null,
      tags = '{}',
      note = null,
      place_label = null,
      updated_at = excluded.updated_at;
    return new;
  end if;

  -- share_level = 'full'
  insert into public.shared_logs (
    log_id, user_id, type, "timestamp", location_kind, share_level,
    bristol_type, size, effort, duration_seconds, color, tags, note, place_label, updated_at
  )
  values (
    new.id, new.user_id, new.type, new."timestamp", new.location_kind, 'full',
    new.bristol_type, new.size, new.effort, new.duration_seconds, new.color,
    coalesce(new.tags, '{}'), new.note, new.place_label, new.updated_at
  )
  on conflict (log_id) do update set
    type = excluded.type,
    "timestamp" = excluded."timestamp",
    location_kind = excluded.location_kind,
    share_level = 'full',
    bristol_type = excluded.bristol_type,
    size = excluded.size,
    effort = excluded.effort,
    duration_seconds = excluded.duration_seconds,
    color = excluded.color,
    tags = excluded.tags,
    note = excluded.note,
    place_label = excluded.place_label,
    updated_at = excluded.updated_at;
  return new;
end;
$$;

-- Remove any previously shared false_alarm rows from friend feeds/leaderboards
delete from public.shared_logs where type = 'false_alarm';

-- 2. Expand allowed emoji reactions on public.log_reactions
alter table public.log_reactions
  drop constraint if exists log_reactions_emoji_check;

alter table public.log_reactions
  add constraint log_reactions_emoji_check
  check (emoji in ('👑', '🔥', '💀', '👏', '😭', '😂', '🫡', '🤯'));

-- 3. 90-second grace window for friend_throne push notifications
create extension if not exists pg_cron;

create table if not exists private.pending_throne_pushes (
  log_id uuid primary key references public.shared_logs(log_id) on delete cascade,
  actor_id uuid not null,
  send_after timestamptz not null
);

alter table private.pending_throne_pushes enable row level security;
revoke all on table private.pending_throne_pushes from public, anon, authenticated;

create index if not exists idx_pending_throne_pushes_send_after
  on private.pending_throne_pushes (send_after);

create or replace function private.dispatch_social_push()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_url text;
  v_secret text;
  v_payload jsonb;
begin
  if tg_table_name = 'shared_logs' then
    -- Only queue fresh throne claims (skip false alarms & >15m offline backfill)
    if new.type <> 'poop' or new."timestamp" < (now() - interval '15 minutes') then
      return new;
    end if;
    -- Wait 90s before notifying friends so Undo / False alarm / backdating cancels cleanly
    insert into private.pending_throne_pushes (log_id, actor_id, send_after)
    values (new.log_id, new.user_id, now() + interval '90 seconds')
    on conflict (log_id) do nothing;
    return new;
  end if;

  select function_url, webhook_secret
    into v_url, v_secret
  from private.push_webhook_config
  where id = 1;

  if v_url is null or v_secret is null or v_url = '' or v_secret = '' then
    return new;
  end if;

  if tg_table_name = 'log_comments' then
    v_payload := jsonb_build_object(
      'event', 'friend_comment',
      'actor_id', new.user_id,
      'log_id', new.log_id,
      'comment_id', new.id,
      'comment_body', left(coalesce(new.body, ''), 140)
    );
  elsif tg_table_name = 'log_reactions' then
    v_payload := jsonb_build_object(
      'event', 'friend_reaction',
      'actor_id', new.user_id,
      'log_id', new.log_id,
      'reaction_emoji', coalesce(new.emoji, '👑')
    );
  else
    return new;
  end if;

  begin
    perform net.http_post(
      url := v_url,
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'x-trono-webhook-secret', v_secret
      ),
      body := v_payload
    );
  exception when others then
    null;
  end;

  return new;
end;
$$;

revoke all on function private.dispatch_social_push() from public, anon, authenticated;

create or replace function private.flush_pending_throne_pushes()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_url text;
  v_secret text;
  v_row record;
begin
  select function_url, webhook_secret
    into v_url, v_secret
  from private.push_webhook_config
  where id = 1;

  for v_row in
    with due as (
      delete from private.pending_throne_pushes
      where send_after <= now()
      returning log_id, actor_id
    )
    select d.log_id, d.actor_id, sl.location_kind
    from due d
    join public.shared_logs sl on sl.log_id = d.log_id
    where sl.type = 'poop'
      and sl."timestamp" >= (now() - interval '15 minutes')
  loop
    if v_url is not null and v_secret is not null and v_url <> '' and v_secret <> '' then
      begin
        perform net.http_post(
          url := v_url,
          headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'x-trono-webhook-secret', v_secret
          ),
          body := jsonb_build_object(
            'event', 'friend_throne',
            'actor_id', v_row.actor_id,
            'log_id', v_row.log_id,
            'location_kind', coalesce(v_row.location_kind, '')
          )
        );
      exception when others then
        null;
      end;
    end if;
  end loop;
end;
$$;

revoke all on function private.flush_pending_throne_pushes() from public, anon, authenticated;

-- Schedule flush job every minute (idempotent by jobname)
select cron.schedule(
  'trono_flush_pending_throne_pushes',
  '* * * * *',
  'select private.flush_pending_throne_pushes();'
);
