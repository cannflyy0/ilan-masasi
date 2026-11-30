-- İlan Masası: gelişmiş ilanlar, iş bildirimleri, aday rehberi ve firma profilleri
-- Supabase Dashboard > SQL Editor > New query bölümünde bu dosyanın tamamını çalıştır.

-- 1) İlan alanları
alter table public.listings
  add column if not exists salary_min numeric(12,2),
  add column if not exists salary_max numeric(12,2),
  add column if not exists salary_period text,
  add column if not exists work_type text,
  add column if not exists experience_level text,
  add column if not exists is_urgent boolean not null default false,
  add column if not exists expires_at timestamptz;

create index if not exists listings_expires_at_idx on public.listings(expires_at);
create index if not exists listings_urgent_created_idx on public.listings(is_urgent desc, created_at desc);
create index if not exists listings_salary_range_idx on public.listings(salary_min, salary_max);

-- 2) İş alarmı tercihleri
create table if not exists public.job_alerts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  keyword text,
  city text,
  category text,
  created_at timestamptz not null default now(),
  constraint job_alerts_keyword_length check (keyword is null or char_length(keyword) <= 100),
  constraint job_alerts_city_length check (city is null or char_length(city) <= 60)
);
create index if not exists job_alerts_user_created_idx on public.job_alerts(user_id, created_at desc);
alter table public.job_alerts enable row level security;
drop policy if exists "Members manage own job alerts" on public.job_alerts;
create policy "Members manage own job alerts" on public.job_alerts
for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
grant select, insert, update, delete on public.job_alerts to authenticated;

-- 3) Yeni ilan eşleşince kayıtlı kullanıcılara uygulama bildirimi
create or replace function public.notify_matching_job_alerts()
returns trigger language plpgsql security definer set search_path = public
as $$
declare
  alert_row record;
begin
  for alert_row in
    select user_id, keyword, city, category from public.job_alerts
  loop
    if alert_row.user_id <> new.user_id
       and (coalesce(trim(alert_row.keyword),'') = '' or
            concat_ws(' ', new.title, new.description, new.category) ilike '%' || trim(alert_row.keyword) || '%')
       and (coalesce(trim(alert_row.city),'') = '' or
            concat_ws(' ', new.city, new.district) ilike '%' || trim(alert_row.city) || '%')
       and (coalesce(trim(alert_row.category),'') = '' or new.category = alert_row.category)
    then
      insert into public.notifications(recipient_id, sender_id, title, body, link)
      values (
        alert_row.user_id,
        new.user_id,
        'Yeni ilan: ' || left(new.title, 140),
        concat_ws(' · ', new.city, new.district, new.category),
        '?ilan=' || new.id::text
      );
    end if;
  end loop;
  return new;
end;
$$;
drop trigger if exists listings_notify_job_alerts on public.listings;
create trigger listings_notify_job_alerts
after insert on public.listings
for each row execute function public.notify_matching_job_alerts();

-- 4) İşverenin başvuru durumunu güncelleyebilmesi
drop policy if exists "Employers update application status" on public.applications;
create policy "Employers update application status" on public.applications
for update to authenticated
using (employer_id = auth.uid())
with check (employer_id = auth.uid());
grant update on public.applications to authenticated;

-- 5) Yalnızca CV'sini herkese açık yapan adayları döndüren güvenli arama
create or replace function public.search_public_candidates(search_term text default null, city_filter text default null)
returns table (
  candidate_id uuid,
  display_name text,
  city text,
  district text,
  cv_summary text,
  cv_experience text,
  cv_skills text,
  cv_education text,
  avatar_url text
)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.display_name, p.business_city, p.business_district,
         p.cv_summary, p.cv_experience, p.cv_skills, p.cv_education, p.avatar_url
  from public.profiles p
  where p.cv_public = true
    and (
      coalesce(trim(search_term),'') = ''
      or concat_ws(' ', p.display_name, p.cv_summary, p.cv_experience, p.cv_skills, p.cv_education)
         ilike '%' || trim(search_term) || '%'
    )
    and (
      coalesce(trim(city_filter),'') = ''
      or concat_ws(' ', p.business_city, p.business_district) ilike '%' || trim(city_filter) || '%'
    )
  order by p.display_name
  limit 60;
$$;
grant execute on function public.search_public_candidates(text,text) to authenticated;

-- 6) İşveren profilini hassas adres/telefon alanlarını açmadan göster
create or replace function public.get_public_employer_profile(employer_id uuid)
returns table (
  profile_id uuid,
  display_name text,
  business_name text,
  city text,
  district text,
  avatar_url text,
  is_verified boolean
)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.display_name, p.business_name, p.business_city, p.business_district,
         p.avatar_url,
         exists(select 1 from public.verified_businesses v where v.user_id = p.id)
  from public.profiles p
  where p.id = employer_id
  limit 1;
$$;
grant execute on function public.get_public_employer_profile(uuid) to anon, authenticated;

-- Güvenlik: bu migration IBAN, ödeme anahtarı veya özel profil adresi yayınlamaz.
