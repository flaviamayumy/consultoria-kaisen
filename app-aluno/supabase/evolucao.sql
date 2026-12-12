-- ---------------------------------------------------------------------
-- EVOLUÇÃO: cargas registradas pelo aluno e feedbacks de ciclo
-- ---------------------------------------------------------------------
create table if not exists public.cargas (
  id         uuid primary key default gen_random_uuid(),
  aluno_id   uuid not null references public.profiles(id) on delete cascade,
  dia        date not null,
  treino_id  uuid references public.treinos(id) on delete set null,
  exercicio  text not null,
  chave      text not null,
  carga      numeric not null,
  reps       text,
  created_at timestamptz not null default now(),
  unique (aluno_id, dia, chave)
);
create index if not exists cargas_aluno_idx on public.cargas (aluno_id, dia);
alter table public.cargas enable row level security;
drop policy if exists cargas_ler on public.cargas;
create policy cargas_ler on public.cargas for select using (aluno_id = auth.uid() or public.e_treinadora());
drop policy if exists cargas_criar on public.cargas;
create policy cargas_criar on public.cargas for insert with check (aluno_id = auth.uid());
drop policy if exists cargas_editar on public.cargas;
create policy cargas_editar on public.cargas for update using (aluno_id = auth.uid()) with check (aluno_id = auth.uid());
drop policy if exists cargas_apagar on public.cargas;
create policy cargas_apagar on public.cargas for delete using (aluno_id = auth.uid() or public.e_treinadora());
grant select, insert, update, delete on public.cargas to authenticated;

create table if not exists public.feedbacks (
  id         uuid primary key default gen_random_uuid(),
  aluno_id   uuid not null references public.profiles(id) on delete cascade,
  rotina_id  uuid references public.rotinas(id) on delete set null,
  inicio     date,
  fim        date,
  texto      text not null default '',
  enviado_em timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists feedbacks_aluno_idx on public.feedbacks (aluno_id);
alter table public.feedbacks enable row level security;
drop policy if exists feedbacks_treinadora on public.feedbacks;
create policy feedbacks_treinadora on public.feedbacks for all using (public.e_treinadora()) with check (public.e_treinadora());
grant select, insert, update, delete on public.feedbacks to authenticated;
