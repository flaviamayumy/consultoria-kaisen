-- Feedbacks de treino (estilo MFit): intensidade, tempo de treino, resposta e "resolvido"
alter table public.checkins
  add column if not exists intensidade  text,
  add column if not exists inicio       timestamptz,
  add column if not exists fim          timestamptz,
  add column if not exists resposta     text,
  add column if not exists respondido_em timestamptz,
  add column if not exists resolvido_em timestamptz;

-- a treinadora pode marcar como resolvido e responder
drop policy if exists checkins_treinadora_editar on public.checkins;
create policy checkins_treinadora_editar on public.checkins for update
  using (public.e_treinadora()) with check (public.e_treinadora());
