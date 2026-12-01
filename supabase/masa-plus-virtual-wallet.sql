-- MASA+ virtual wallet setup
-- Run this file once in Supabase Dashboard > SQL Editor > New query.
-- This stores non-transferable, non-purchasable demo points only.

create table if not exists public.masa_virtual_wallets (
  user_id uuid primary key references auth.users(id) on delete cascade,
  balance integer not null default 10000 check (balance >= 0 and balance <= 1000000000),
  rounds integer not null default 0 check (rounds >= 0),
  net integer not null default 0,
  last_bonus date,
  history jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);

alter table public.masa_virtual_wallets enable row level security;
drop policy if exists "Users can read their own MASA virtual wallet" on public.masa_virtual_wallets;
create policy "Users can read their own MASA virtual wallet"
on public.masa_virtual_wallets for select to authenticated
using (auth.uid() = user_id);

create or replace function public.masa_get_virtual_wallet()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare v public.masa_virtual_wallets;
begin
  if auth.uid() is null then raise exception 'Giriş yapmalısın.'; end if;
  insert into public.masa_virtual_wallets(user_id) values(auth.uid())
  on conflict(user_id) do nothing;
  select * into v from public.masa_virtual_wallets where user_id = auth.uid();
  return to_jsonb(v);
end;
$$;

create or replace function public.masa_save_virtual_wallet(
  p_balance integer,
  p_rounds integer,
  p_net integer,
  p_last_bonus date,
  p_history jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare v public.masa_virtual_wallets;
begin
  if auth.uid() is null then raise exception 'Giriş yapmalısın.'; end if;
  if p_balance is null or p_balance < 0 or p_balance > 1000000000
     or p_rounds is null or p_rounds < 0
     or p_net is null
     or jsonb_typeof(coalesce(p_history,'[]'::jsonb)) <> 'array' then
    raise exception 'Geçersiz sanal cüzdan verisi.';
  end if;
  insert into public.masa_virtual_wallets(user_id,balance,rounds,net,last_bonus,history,updated_at)
  values(auth.uid(),p_balance,p_rounds,p_net,p_last_bonus,coalesce(p_history,'[]'::jsonb),now())
  on conflict(user_id) do update set
    balance=excluded.balance, rounds=excluded.rounds, net=excluded.net,
    last_bonus=excluded.last_bonus, history=excluded.history, updated_at=now()
  returning * into v;
  return to_jsonb(v);
end;
$$;

revoke all on function public.masa_get_virtual_wallet() from public;
revoke all on function public.masa_save_virtual_wallet(integer,integer,integer,date,jsonb) from public;
grant execute on function public.masa_get_virtual_wallet() to authenticated;
grant execute on function public.masa_save_virtual_wallet(integer,integer,integer,date,jsonb) to authenticated;
