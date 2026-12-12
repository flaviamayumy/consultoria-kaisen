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
