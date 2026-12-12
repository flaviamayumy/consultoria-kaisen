-- ---------------------------------------------------------------------
-- ROTINAS (periodização: Adaptação, Mesociclo I, Troca 1…) e AERÓBICO
-- ---------------------------------------------------------------------
create table if not exists public.rotinas (
  id          uuid primary key default gen_random_uuid(),
  aluno_id    uuid not null references public.profiles(id) on delete cascade,
  nome        text not null,
  inicio      date,
  fim         date,
  objetivo    text,
  nivel       text,
  arquivada   boolean not null default false,
  excluida_em timestamptz,
  created_at  timestamptz not null default now()
);
create index if not exists rotinas_aluno_idx on public.rotinas (aluno_id);

alter table public.rotinas enable row level security;
drop policy if exists rotinas_ler on public.rotinas;
create policy rotinas_ler on public.rotinas for select
  using (aluno_id = auth.uid() or public.e_treinadora());
drop policy if exists rotinas_escrever on public.rotinas;
create policy rotinas_escrever on public.rotinas for all
  using (public.e_treinadora()) with check (public.e_treinadora());
grant select, insert, update, delete on public.rotinas to authenticated;

alter table public.treinos add column if not exists rotina_id uuid references public.rotinas(id) on delete cascade;
create index if not exists treinos_rotina_idx on public.treinos (rotina_id);

-- treinos que já existiam: entram numa rotina "Rotina atual" de cada aluno
do $$
declare a record; nova uuid;
begin
  for a in select aluno_id, min(created_at)::date as ini from public.treinos where rotina_id is null group by aluno_id loop
    insert into public.rotinas (aluno_id, nome, inicio) values (a.aluno_id, 'Rotina atual', a.ini) returning id into nova;
    update public.treinos set rotina_id = nova where aluno_id = a.aluno_id and rotina_id is null and not arquivado;
    update public.treinos set rotina_id = nova where aluno_id = a.aluno_id and rotina_id is null;
  end loop;
end $$;

create table if not exists public.aerobicos (
  id          uuid primary key default gen_random_uuid(),
  aluno_id    uuid not null references public.profiles(id) on delete cascade,
  modalidade  text not null,
  duracao     text,
  intensidade text,
  frequencia  text,
  momento     text,
  observacao  text,
  ativo       boolean not null default true,
  ordem       int not null default 0,
  created_at  timestamptz not null default now()
);
create index if not exists aerobicos_aluno_idx on public.aerobicos (aluno_id);
alter table public.aerobicos enable row level security;
drop policy if exists aerobicos_ler on public.aerobicos;
create policy aerobicos_ler on public.aerobicos for select
  using (aluno_id = auth.uid() or public.e_treinadora());
drop policy if exists aerobicos_escrever on public.aerobicos;
create policy aerobicos_escrever on public.aerobicos for all
  using (public.e_treinadora()) with check (public.e_treinadora());
grant select, insert, update, delete on public.aerobicos to authenticated;
