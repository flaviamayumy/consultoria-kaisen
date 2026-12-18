-- Notificações: avisa a treinadora quando um aluno finaliza o treino (check-in)
alter table public.checkins add column if not exists notificado_em timestamptz;

create table if not exists public.push_inscricoes (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references public.profiles(id) on delete cascade,
  endpoint   text not null unique,
  p256dh     text not null,
  auth       text not null,
  created_at timestamptz not null default now()
);
alter table public.push_inscricoes enable row level security;
drop policy if exists "push: ver as minhas" on public.push_inscricoes;
create policy "push: ver as minhas" on public.push_inscricoes for select using (user_id = auth.uid());
drop policy if exists "push: criar as minhas" on public.push_inscricoes;
create policy "push: criar as minhas" on public.push_inscricoes for insert with check (user_id = auth.uid());
drop policy if exists "push: atualizar as minhas" on public.push_inscricoes;
create policy "push: atualizar as minhas" on public.push_inscricoes for update using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "push: apagar as minhas" on public.push_inscricoes;
create policy "push: apagar as minhas" on public.push_inscricoes for delete using (user_id = auth.uid());

-- chaves do servidor de notificações (geradas pela própria função; ninguém lê pelo app)
create table if not exists public.push_config (
  id      int primary key default 1 check (id = 1),
  publica text not null,
  privada jsonb not null
);
alter table public.push_config enable row level security;

create extension if not exists pg_net with schema extensions;

-- O aviso é disparado pelo próprio app do aluno logo após o check-in (função "notificar", com o login dele).
drop trigger if exists checkins_notificar on public.checkins;
drop function if exists public.notificar_checkin();

-- Permissões que a função "notificar" (servidor) precisa
grant select, update on public.checkins to service_role;
grant select on public.profiles to service_role;
grant select, delete on public.push_inscricoes to service_role;
grant select, insert on public.push_config to service_role;

-- cada usuário grava a inscrição do próprio celular (RLS limita ao próprio registro)
grant select, insert, update, delete on public.push_inscricoes to authenticated;
