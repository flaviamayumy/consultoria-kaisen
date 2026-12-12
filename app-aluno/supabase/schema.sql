-- =====================================================================
-- KAISEN · Área do aluno — banco de dados (versão 2)
-- Abas: Anamnese, Treinos, Check-in e Fotos de antes e depois.
-- Pode rodar mais de uma vez sem problema.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------
-- PERFIS (um por conta criada no Authentication)
-- ---------------------------------------------------------------------
create table if not exists public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  email       text,
  nome        text not null default '',
  nome_social text,
  pronomes    text,
  papel       text not null default 'aluno' check (papel in ('aluno', 'treinadora')),
  created_at  timestamptz not null default now()
);

create or replace function public.criar_perfil()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email) values (new.id, new.email)
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists ao_criar_usuario on auth.users;
create trigger ao_criar_usuario
  after insert on auth.users
  for each row execute function public.criar_perfil();

-- contas que já existiam antes deste script
insert into public.profiles (id, email)
select id, email from auth.users
on conflict (id) do nothing;

create or replace function public.e_treinadora()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and papel = 'treinadora');
$$;

alter table public.profiles enable row level security;

drop policy if exists perfis_ler on public.profiles;
create policy perfis_ler on public.profiles for select
  using (id = auth.uid() or public.e_treinadora());

drop policy if exists perfis_editar on public.profiles;
create policy perfis_editar on public.profiles for update
  using (id = auth.uid() or public.e_treinadora())
  with check (id = auth.uid() or public.e_treinadora());

-- ninguém muda o próprio papel pelo app
revoke update on public.profiles from authenticated, anon;
grant update (nome, nome_social, pronomes) on public.profiles to authenticated;

-- ---------------------------------------------------------------------
-- ANAMNESE (uma por aluno)
-- ---------------------------------------------------------------------
create table if not exists public.anamneses (
  aluno_id      uuid primary key references public.profiles(id) on delete cascade,
  respostas     jsonb not null default '{}'::jsonb,
  consentimento boolean not null default false,
  updated_at    timestamptz not null default now()
);

alter table public.anamneses enable row level security;

drop policy if exists anamnese_ler on public.anamneses;
create policy anamnese_ler on public.anamneses for select
  using (aluno_id = auth.uid() or public.e_treinadora());

drop policy if exists anamnese_criar on public.anamneses;
create policy anamnese_criar on public.anamneses for insert
  with check ((aluno_id = auth.uid() and consentimento) or public.e_treinadora());

drop policy if exists anamnese_editar on public.anamneses;
create policy anamnese_editar on public.anamneses for update
  using (aluno_id = auth.uid() or public.e_treinadora())
  with check ((aluno_id = auth.uid() and consentimento) or public.e_treinadora());

-- ---------------------------------------------------------------------
-- TREINOS (fichas montadas pela treinadora)
-- ---------------------------------------------------------------------
create table if not exists public.treinos (
  id          uuid primary key default gen_random_uuid(),
  aluno_id    uuid not null references public.profiles(id) on delete cascade,
  nome        text not null,
  observacoes text,
  ordem       int not null default 0,
  arquivado   boolean not null default false,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists treinos_aluno_idx on public.treinos (aluno_id);

create table if not exists public.treino_itens (
  id         uuid primary key default gen_random_uuid(),
  treino_id  uuid not null references public.treinos(id) on delete cascade,
  exercicio  text not null,
  video_url  text,
  series     text,
  repeticoes text,
  carga      text,
  descanso   text,
  observacao text,
  ordem      int not null default 0
);
alter table public.treino_itens add column if not exists blocos jsonb;
create index if not exists itens_treino_idx on public.treino_itens (treino_id);

alter table public.treinos      enable row level security;
alter table public.treino_itens enable row level security;

drop policy if exists treinos_ler on public.treinos;
create policy treinos_ler on public.treinos for select
  using (aluno_id = auth.uid() or public.e_treinadora());

drop policy if exists treinos_escrever on public.treinos;
create policy treinos_escrever on public.treinos for all
  using (public.e_treinadora()) with check (public.e_treinadora());

drop policy if exists itens_ler on public.treino_itens;
create policy itens_ler on public.treino_itens for select
  using (public.e_treinadora() or exists (
    select 1 from public.treinos t where t.id = treino_id and t.aluno_id = auth.uid()));

drop policy if exists itens_escrever on public.treino_itens;
create policy itens_escrever on public.treino_itens for all
  using (public.e_treinadora()) with check (public.e_treinadora());

-- ---------------------------------------------------------------------
-- CHECK-IN (um por aluno por dia)
-- ---------------------------------------------------------------------
create table if not exists public.checkins (
  id          uuid primary key default gen_random_uuid(),
  aluno_id    uuid not null references public.profiles(id) on delete cascade,
  dia         date not null,
  treino_id   uuid references public.treinos(id) on delete set null,
  treino_nome text,
  nota        text,
  created_at  timestamptz not null default now(),
  unique (aluno_id, dia)
);
create index if not exists checkins_aluno_idx on public.checkins (aluno_id, dia desc);

alter table public.checkins enable row level security;

drop policy if exists checkins_ler on public.checkins;
create policy checkins_ler on public.checkins for select
  using (aluno_id = auth.uid() or public.e_treinadora());

drop policy if exists checkins_criar on public.checkins;
create policy checkins_criar on public.checkins for insert
  with check (aluno_id = auth.uid());

drop policy if exists checkins_editar on public.checkins;
create policy checkins_editar on public.checkins for update
  using (aluno_id = auth.uid()) with check (aluno_id = auth.uid());

drop policy if exists checkins_apagar on public.checkins;
create policy checkins_apagar on public.checkins for delete
  using (aluno_id = auth.uid() or public.e_treinadora());

-- ---------------------------------------------------------------------
-- FOTOS (antes e depois) — arquivo no Storage privado + registro aqui
-- ---------------------------------------------------------------------
create table if not exists public.fotos (
  id         uuid primary key default gen_random_uuid(),
  aluno_id   uuid not null references public.profiles(id) on delete cascade,
  dia        date not null default current_date,
  angulo     text not null default 'frente' check (angulo in ('frente', 'lado', 'lado_braco', 'costas', 'costas_braco', 'outra')),
  caminho    text not null,
  created_at timestamptz not null default now()
);
create index if not exists fotos_aluno_idx on public.fotos (aluno_id, dia);

alter table public.fotos enable row level security;

drop policy if exists fotos_ler on public.fotos;
create policy fotos_ler on public.fotos for select
  using (aluno_id = auth.uid() or public.e_treinadora());

drop policy if exists fotos_criar on public.fotos;
create policy fotos_criar on public.fotos for insert
  with check (aluno_id = auth.uid() or public.e_treinadora());

drop policy if exists fotos_apagar on public.fotos;
create policy fotos_apagar on public.fotos for delete
  using (aluno_id = auth.uid() or public.e_treinadora());

insert into storage.buckets (id, name, public)
values ('fotos', 'fotos', false)
on conflict (id) do nothing;

drop policy if exists fotos_arquivo_ler on storage.objects;
create policy fotos_arquivo_ler on storage.objects for select
  using (bucket_id = 'fotos' and ((storage.foldername(name))[1] = auth.uid()::text or public.e_treinadora()));

drop policy if exists fotos_arquivo_enviar on storage.objects;
create policy fotos_arquivo_enviar on storage.objects for insert
  with check (bucket_id = 'fotos' and ((storage.foldername(name))[1] = auth.uid()::text or public.e_treinadora()));

drop policy if exists fotos_arquivo_apagar on storage.objects;
create policy fotos_arquivo_apagar on storage.objects for delete
  using (bucket_id = 'fotos' and ((storage.foldername(name))[1] = auth.uid()::text or public.e_treinadora()));

-- ---------------------------------------------------------------------
-- ACESSO PELO APP: só para quem está logado (as regras acima limitam o que cada um vê)
-- ---------------------------------------------------------------------
grant usage on schema public to authenticated;
grant select on public.profiles to authenticated;
grant update (nome, nome_social, pronomes) on public.profiles to authenticated;
grant select, insert, update, delete on public.anamneses, public.treinos, public.treino_itens, public.checkins, public.fotos to authenticated;

-- ---------------------------------------------------------------------
-- BIBLIOTECA DE VÍDEOS (só a treinadora cadastra; os links vão para os treinos)
-- ---------------------------------------------------------------------
create table if not exists public.videos (
  id         uuid primary key default gen_random_uuid(),
  nome       text not null,
  url        text not null,
  caminho    text,
  tamanho    bigint not null default 0,
  created_at timestamptz not null default now()
);
create unique index if not exists videos_nome_key on public.videos (lower(btrim(nome)));

alter table public.videos enable row level security;
drop policy if exists videos_treinadora on public.videos;
create policy videos_treinadora on public.videos for all
  using (public.e_treinadora()) with check (public.e_treinadora());
grant select, insert, update, delete on public.videos to authenticated;

-- exercícios alternativos dentro de cada exercício do treino
alter table public.treino_itens add column if not exists alternativos jsonb;

-- pasta de arquivos de vídeo: pública para assistir, só a treinadora envia/apaga
insert into storage.buckets (id, name, public, file_size_limit)
values ('videos', 'videos', true, 52428800)
on conflict (id) do update set public = true, file_size_limit = 52428800;

drop policy if exists videos_arquivo_enviar on storage.objects;
create policy videos_arquivo_enviar on storage.objects for insert
  with check (bucket_id = 'videos' and public.e_treinadora());
drop policy if exists videos_arquivo_atualizar on storage.objects;
create policy videos_arquivo_atualizar on storage.objects for update
  using (bucket_id = 'videos' and public.e_treinadora());
drop policy if exists videos_arquivo_apagar on storage.objects;
create policy videos_arquivo_apagar on storage.objects for delete
  using (bucket_id = 'videos' and public.e_treinadora());
drop policy if exists videos_arquivo_ler on storage.objects;
create policy videos_arquivo_ler on storage.objects for select
  using (bucket_id = 'videos');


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

-- ---------------------------------------------------------------------
-- BASE DE EXERCÍCIOS (vídeo + características + marcações)
-- ---------------------------------------------------------------------
create table if not exists public.exercicios (
  id            uuid primary key default gen_random_uuid(),
  nome          text not null,
  grupos        text[] not null default '{}',
  equipamento   text,
  marcacoes     text[] not null default '{}',
  instrucoes    text,
  serie_padrao  jsonb,
  video_url     text,
  video_caminho text,
  video_tamanho bigint not null default 0,
  created_at    timestamptz not null default now()
);
create unique index if not exists exercicios_nome_key on public.exercicios (lower(btrim(nome)));
alter table public.exercicios enable row level security;
drop policy if exists exercicios_treinadora on public.exercicios;
create policy exercicios_treinadora on public.exercicios for all
  using (public.e_treinadora()) with check (public.e_treinadora());
grant select, insert, update, delete on public.exercicios to authenticated;

-- vídeos que já estavam na biblioteca viram exercícios da base
insert into public.exercicios (nome, video_url, video_caminho, video_tamanho)
select v.nome, v.url, v.caminho, v.tamanho from public.videos v
where not exists (select 1 from public.exercicios e where lower(btrim(e.nome)) = lower(btrim(v.nome)));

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

-- ---------------------------------------------------------------------
-- A TREINADORA (conta da Flávia)
-- ---------------------------------------------------------------------
update public.profiles set papel = 'treinadora', nome = coalesce(nullif(nome, ''), 'Flávia Mayumi')
where lower(email) = 'flavia.mayumy@gmail.com';
