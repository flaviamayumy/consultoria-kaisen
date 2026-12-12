-- Fotos: novos ângulos "lado com braço erguido" e "costas com braço erguido"
alter table public.fotos drop constraint if exists fotos_angulo_check;
alter table public.fotos add constraint fotos_angulo_check
  check (angulo in ('frente', 'lado', 'lado_braco', 'costas', 'costas_braco', 'outra'));
