-- ===================================================================
--  DUEL — schéma complet (à exécuter dans Supabase → SQL Editor)
--  Idempotent : peut être relancé sans risque, ne supprime aucune
--  donnée et ne touche pas aux tables profiles / daily_results.
-- ===================================================================

create table if not exists duels (
  id          text primary key,
  created_at  timestamptz default now(),
  status      text        default 'waiting',   -- waiting | playing | done
  started_at  timestamptz,
  p1_id uuid, p1_pseudo text, p1_level int, p1_badge text,
  p2_id uuid, p2_pseudo text, p2_level int, p2_badge text,
  word1 text, word2 text,
  p1_tries int, p1_ms int, p1_done boolean default false, p1_won boolean,
  p2_tries int, p2_ms int, p2_done boolean default false, p2_won boolean
);

-- Colonnes ajoutées après la première version (revanche + émotes)
alter table duels add column if not exists rematch_code text;
alter table duels add column if not exists p1_emote text;
alter table duels add column if not exists p2_emote text;

-- Colonnes de la Course à l'écriture : kind distingue les deux jeux,
-- words contient la suite de mots partagée par les deux joueurs.
alter table duels add column if not exists kind text default 'duel';
alter table duels add column if not exists words text;

-- Essais transmis au fil de la partie, pour que celui qui a fini puisse
-- suivre la grille de son adversaire. Aucune fuite : chacun devine le mot
-- choisi par l'autre, donc voir ces essais n'apprend rien sur le sien.
alter table duels add column if not exists p1_moves text;
alter table duels add column if not exists p2_moves text;

-- Thème de la course, en clair : il n'a rien de secret (les deux joueurs le
-- voient) et il permet à la base de tenir elle-même les records par thème.
alter table duels add column if not exists race_theme text;

-- Meilleur temps par thème. Écrit uniquement par race_record_check ci-dessous,
-- donc non manipulable depuis un téléphone.
create table if not exists race_records (
  theme     text primary key,
  player_id uuid,
  pseudo    text,
  ms        int,
  words     int,
  at        timestamptz default now()
);
alter table race_records enable row level security;
drop policy if exists "lecture records" on race_records;
create policy "lecture records" on race_records for select using (true);

-- Classement Elo du Duel. Le calcul est fait par la base (voir duel_apply_elo) :
-- elle possède déjà les deux résultats, donc le verdict n'est pas manipulable
-- depuis un téléphone. Le client lit ces valeurs mais ne les écrit jamais.
alter table profiles add column if not exists elo int default 1000;
alter table profiles add column if not exists elo_games int default 0;
alter table duels add column if not exists p1_elo int;
alter table duels add column if not exists p2_elo int;
alter table duels add column if not exists p1_elo_delta int;
alter table duels add column if not exists p2_elo_delta int;
create index if not exists profiles_elo_idx on profiles (elo desc);

-- Salon public : visible par tous, rejoignable sans code.
alter table duels add column if not exists is_public boolean default false;
create index if not exists duels_public_idx
  on duels (kind, status, created_at) where is_public;

create index if not exists duels_created_idx on duels (created_at);

alter table duels enable row level security;
-- Aucune écriture directe : tout passe par les fonctions ci-dessous.

-- ---------- Ménage des anciens lobbies ----------
-- Un salon jamais rejoint ne sert plus après 2 h ; toute partie est effacée
-- après 24 h. Cela évite que la table grossisse sans fin et libère les codes.
create or replace function duel_gc() returns void language sql security definer as $$
  delete from duels
   where (status = 'waiting' and created_at < now() - interval '2 hours')
      or created_at < now() - interval '24 hours';
$$;

-- ---------- Créer un duel ----------
create or replace function duel_create(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_word text
) returns duels language plpgsql security definer as $$
declare v_code text; v_row duels; v_n int := 0;
begin
  perform duel_gc();
  loop
    v_n := v_n + 1;
    v_code := '';
    for i in 1..5 loop
      v_code := v_code || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789',
                                 1 + floor(random() * 32)::int, 1);
    end loop;
    begin
      insert into duels (id, status, p1_id, p1_pseudo, p1_level, p1_badge, word1, p1_elo)
      values (v_code, 'waiting', p_id, p_pseudo, p_level, p_badge, p_word,
              coalesce((select elo from profiles where id = p_id), 1000))
      returning * into v_row;
      return v_row;
    exception when unique_violation then
      if v_n > 12 then raise exception 'code-indisponible'; end if;
    end;
  end loop;
end $$;

-- ---------- Rejoindre (atomique : un seul adversaire possible) ----------
create or replace function duel_join(
  p_code text, p_id uuid, p_pseudo text, p_level int, p_badge text, p_word text
) returns duels language plpgsql security definer as $$
declare v_row duels; v_code text := upper(trim(p_code));
begin
  update duels set
    p2_id = p_id, p2_pseudo = p_pseudo, p2_level = p_level, p2_badge = p_badge,
    word2 = p_word, status = 'playing',
    p2_elo = coalesce((select elo from profiles where id = p_id), 1000),
    started_at = coalesce(started_at, now())
  where id = v_code
    and p1_id <> p_id
    and (p2_id is null or p2_id = p_id)
    and created_at > now() - interval '2 hours'
  returning * into v_row;

  if v_row.id is null then
    if not exists (select 1 from duels where id = v_code) then
      raise exception 'introuvable';
    elsif exists (select 1 from duels where id = v_code and p1_id = p_id) then
      raise exception 'soi-meme';
    elsif exists (select 1 from duels where id = v_code
                    and created_at <= now() - interval '2 hours') then
      raise exception 'expiree';
    else
      raise exception 'complet';
    end if;
  end if;
  return v_row;
end $$;

-- ---------- Lire l'état ----------
create or replace function duel_get(p_code text)
returns duels language sql security definer stable as $$
  select * from duels where id = upper(trim(p_code));
$$;

-- ---------- Enregistrer son résultat ----------
create or replace function duel_report(
  p_code text, p_id uuid, p_tries int, p_ms int, p_won boolean
) returns duels language plpgsql security definer as $$
declare v_row duels; v_code text := upper(trim(p_code));
begin
  update duels set
    p1_tries = case when p1_id = p_id then p_tries else p1_tries end,
    p1_ms    = case when p1_id = p_id then p_ms    else p1_ms    end,
    p1_won   = case when p1_id = p_id then p_won   else p1_won   end,
    p1_done  = case when p1_id = p_id then true    else p1_done  end,
    p2_tries = case when p2_id = p_id then p_tries else p2_tries end,
    p2_ms    = case when p2_id = p_id then p_ms    else p2_ms    end,
    p2_won   = case when p2_id = p_id then p_won   else p2_won   end,
    p2_done  = case when p2_id = p_id then true    else p2_done  end
  where id = v_code and (p1_id = p_id or p2_id = p_id)
  returning * into v_row;

  if v_row.id is null then raise exception 'introuvable'; end if;

  if coalesce(v_row.kind,'duel') = 'race' and p_won then
    perform race_record_check(v_code, p_id);        -- suite terminée : record éventuel
  end if;

  if coalesce(v_row.p1_done,false) and coalesce(v_row.p2_done,false) then
    update duels set status = 'done' where id = v_code returning * into v_row;
    perform duel_apply_elo(v_code);                       -- classement mis à jour une seule fois
    select * into v_row from duels where id = v_code;     -- on renvoie la ligne avec les deltas
  end if;
  return v_row;
end $$;

-- ---------- Revanche (atomique : le 1er crée, le 2e rejoint) ----------
create or replace function duel_rematch(
  p_code text, p_id uuid, p_pseudo text, p_level int, p_badge text, p_word text
) returns duels language plpgsql security definer as $$
declare v_old duels; v_code text := upper(trim(p_code));
begin
  select * into v_old from duels where id = v_code for update;
  if v_old.id is null then raise exception 'introuvable'; end if;

  if v_old.rematch_code is null then
    -- je lance la revanche : je crée le nouveau duel et j'inscris son code
    declare v_new duels;
    begin
      v_new := duel_create(p_id, p_pseudo, p_level, p_badge, p_word);
      update duels set rematch_code = v_new.id where id = v_code;
      return v_new;
    end;
  else
    -- l'adversaire l'a déjà lancée : je la rejoins
    return duel_join(v_old.rematch_code, p_id, p_pseudo, p_level, p_badge, p_word);
  end if;
end $$;

-- ---------- Envoyer une émote ----------
create or replace function duel_emote(p_code text, p_id uuid, p_emote text)
returns duels language plpgsql security definer as $$
declare v_row duels; v_code text := upper(trim(p_code));
begin
  update duels set
    p1_emote = case when p1_id = p_id then p_emote else p1_emote end,
    p2_emote = case when p2_id = p_id then p_emote else p2_emote end
  where id = v_code and (p1_id = p_id or p2_id = p_id)
  returning * into v_row;
  if v_row.id is null then raise exception 'introuvable'; end if;
  return v_row;
end $$;

-- ===================================================================
--  COURSE À L'ÉCRITURE (kind = 'race')
--  Le créateur fixe la suite de mots ; celui qui rejoint la reçoit,
--  pour que les deux joueurs recopient exactement les mêmes mots.
-- ===================================================================

-- Ancienne signature conservée pour les clients pas encore mis à jour :
-- ils jouent normalement mais ne peuvent pas battre de record (thème inconnu).
create or replace function race_create(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_words text, p_theme text
) returns duels language plpgsql security definer as $$
declare v_code text; v_row duels; v_n int := 0;
begin
  perform duel_gc();
  loop
    v_n := v_n + 1;
    v_code := '';
    for i in 1..5 loop
      v_code := v_code || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789',
                                 1 + floor(random() * 32)::int, 1);
    end loop;
    begin
      insert into duels (id, status, kind, p1_id, p1_pseudo, p1_level, p1_badge, words, race_theme)
      values (v_code, 'waiting', 'race', p_id, p_pseudo, p_level, p_badge, p_words, p_theme)
      returning * into v_row;
      return v_row;
    exception when unique_violation then
      if v_n > 12 then raise exception 'code-indisponible'; end if;
    end;
  end loop;
end $$;

-- Ancienne signature conservée pour les clients pas encore mis à jour : ils
-- jouent normalement mais ne peuvent pas battre de record (thème inconnu).
create or replace function race_create(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_words text
) returns duels language sql security definer as $$
  select race_create(p_id, p_pseudo, p_level, p_badge, p_words, null::text);
$$;

-- Rejoindre une course : pas de mot à fournir, la suite est déjà fixée.
create or replace function race_join(
  p_code text, p_id uuid, p_pseudo text, p_level int, p_badge text
) returns duels language plpgsql security definer as $$
declare v_row duels; v_code text := upper(trim(p_code));
begin
  update duels set
    p2_id = p_id, p2_pseudo = p_pseudo, p2_level = p_level, p2_badge = p_badge,
    status = 'playing', started_at = coalesce(started_at, now())
  where id = v_code
    and kind = 'race'
    and p1_id <> p_id
    and (p2_id is null or p2_id = p_id)
    and created_at > now() - interval '2 hours'
  returning * into v_row;

  if v_row.id is null then
    if not exists (select 1 from duels where id = v_code) then
      raise exception 'introuvable';
    elsif exists (select 1 from duels where id = v_code and kind <> 'race') then
      raise exception 'mauvais-type';
    elsif exists (select 1 from duels where id = v_code and p1_id = p_id) then
      raise exception 'soi-meme';
    elsif exists (select 1 from duels where id = v_code
                    and created_at <= now() - interval '2 hours') then
      raise exception 'expiree';
    else
      raise exception 'complet';
    end if;
  end if;
  return v_row;
end $$;

-- Revanche de course : le 1er relance, le 2e rejoint (même principe que le duel).
create or replace function race_rematch(
  p_code text, p_id uuid, p_pseudo text, p_level int, p_badge text, p_words text, p_theme text
) returns duels language plpgsql security definer as $$
declare v_old duels; v_code text := upper(trim(p_code));
begin
  select * into v_old from duels where id = v_code for update;
  if v_old.id is null then raise exception 'introuvable'; end if;

  if v_old.rematch_code is null then
    declare v_new duels;
    begin
      v_new := race_create(p_id, p_pseudo, p_level, p_badge, p_words, p_theme);
      update duels set rematch_code = v_new.id where id = v_code;
      return v_new;
    end;
  else
    return race_join(v_old.rematch_code, p_id, p_pseudo, p_level, p_badge);
  end if;
end $$;

create or replace function race_rematch(
  p_code text, p_id uuid, p_pseudo text, p_level int, p_badge text, p_words text
) returns duels language sql security definer as $$
  select race_rematch(p_code, p_id, p_pseudo, p_level, p_badge, p_words, null::text);
$$;

-- ===================================================================
--  PARTIES PUBLIQUES
--  Un seul geste : on rejoint le salon public en attente s'il en existe
--  un, sinon on en ouvre un. "for update skip locked" garantit que deux
--  joueurs simultanés ne prennent jamais le même salon.
-- ===================================================================

create or replace function duel_quick(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_word text
) returns duels language plpgsql security definer as $$
declare v_row duels; v_code text; v_n int := 0; v_target text;
begin
  perform duel_gc();

  select id into v_target
    from duels
   where kind = 'duel' and coalesce(is_public, false) and status = 'waiting'
     and p1_id <> p_id and p2_id is null
     and created_at > now() - interval '30 minutes'
   order by created_at
   limit 1
   for update skip locked;

  if v_target is not null then
    return duel_join(v_target, p_id, p_pseudo, p_level, p_badge, p_word);
  end if;

  loop
    v_n := v_n + 1;
    v_code := '';
    for i in 1..5 loop
      v_code := v_code || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789',
                                 1 + floor(random() * 32)::int, 1);
    end loop;
    begin
      insert into duels (id, status, kind, is_public, p1_id, p1_pseudo, p1_level, p1_badge, word1)
      values (v_code, 'waiting', 'duel', true, p_id, p_pseudo, p_level, p_badge, p_word)
      returning * into v_row;
      return v_row;
    exception when unique_violation then
      if v_n > 12 then raise exception 'code-indisponible'; end if;
    end;
  end loop;
end $$;

create or replace function race_quick(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_words text, p_theme text
) returns duels language plpgsql security definer as $$
declare v_row duels; v_code text; v_n int := 0; v_target text;
begin
  perform duel_gc();

  select id into v_target
    from duels
   where kind = 'race' and coalesce(is_public, false) and status = 'waiting'
     and p1_id <> p_id and p2_id is null
     and created_at > now() - interval '30 minutes'
   order by created_at
   limit 1
   for update skip locked;

  if v_target is not null then
    return race_join(v_target, p_id, p_pseudo, p_level, p_badge);
  end if;

  loop
    v_n := v_n + 1;
    v_code := '';
    for i in 1..5 loop
      v_code := v_code || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789',
                                 1 + floor(random() * 32)::int, 1);
    end loop;
    begin
      insert into duels (id, status, kind, is_public, p1_id, p1_pseudo, p1_level, p1_badge, words, race_theme)
      values (v_code, 'waiting', 'race', true, p_id, p_pseudo, p_level, p_badge, p_words, p_theme)
      returning * into v_row;
      return v_row;
    exception when unique_violation then
      if v_n > 12 then raise exception 'code-indisponible'; end if;
    end;
  end loop;
end $$;

create or replace function race_quick(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_words text
) returns duels language sql security definer as $$
  select race_quick(p_id, p_pseudo, p_level, p_badge, p_words, null::text);
$$;

-- ---------- Nombre de salons publics en attente ----------
-- Même filtre que l'appariement, pour que le compte affiché corresponde
-- exactement aux salons qu'on peut effectivement rejoindre.
create or replace function mp_waiting(p_kind text)
returns int language sql security definer stable as $$
  select count(*)::int
    from duels
   where kind = p_kind
     and coalesce(is_public, false)
     and status = 'waiting'
     and p2_id is null
     and created_at > now() - interval '30 minutes';
$$;

-- ---------- Suivi des essais en direct ----------
create or replace function duel_moves(p_code text, p_id uuid, p_moves text)
returns duels language plpgsql security definer as $$
declare v_row duels; v_code text := upper(trim(p_code));
begin
  update duels set
    p1_moves = case when p1_id = p_id then p_moves else p1_moves end,
    p2_moves = case when p2_id = p_id then p_moves else p2_moves end
  where id = v_code and (p1_id = p_id or p2_id = p_id)
  returning * into v_row;
  if v_row.id is null then raise exception 'introuvable'; end if;
  return v_row;
end $$;

-- ---------- Classement Elo (Duel uniquement) ----------
-- Appelée une seule fois par duel, quand les deux joueurs ont terminé.
create or replace function duel_apply_elo(p_code text)
returns void language plpgsql security definer as $$
declare
  d duels; ea numeric; sa numeric;
  ra int; rb int; ga int; gb int; ka int; kb int; na int; nb int;
begin
  select * into d from duels where id = p_code for update;
  if d.id is null then return; end if;
  if coalesce(d.kind,'duel') <> 'duel' then return; end if;      -- la Course n'est pas classée
  if d.p1_id is null or d.p2_id is null or d.p1_id = d.p2_id then return; end if;
  if not (coalesce(d.p1_done,false) and coalesce(d.p2_done,false)) then return; end if;
  if d.p1_elo_delta is not null then return; end if;              -- déjà appliqué

  select coalesce(elo,1000), coalesce(elo_games,0) into ra, ga from profiles where id = d.p1_id;
  if not found then ra := 1000; ga := 0; end if;
  select coalesce(elo,1000), coalesce(elo_games,0) into rb, gb from profiles where id = d.p2_id;
  if not found then rb := 1000; gb := 0; end if;

  -- verdict : exactement les règles du jeu (le moins d'essais, puis le temps)
  if coalesce(d.p1_won,false) and not coalesce(d.p2_won,false) then sa := 1;
  elsif coalesce(d.p2_won,false) and not coalesce(d.p1_won,false) then sa := 0;
  elsif coalesce(d.p1_won,false) and coalesce(d.p2_won,false) then
    if    coalesce(d.p1_tries,99) < coalesce(d.p2_tries,99) then sa := 1;
    elsif coalesce(d.p2_tries,99) < coalesce(d.p1_tries,99) then sa := 0;
    elsif coalesce(d.p1_ms,0) < coalesce(d.p2_ms,0) then sa := 1;
    elsif coalesce(d.p2_ms,0) < coalesce(d.p1_ms,0) then sa := 0;
    else sa := 0.5; end if;
  else sa := 0.5; end if;                                          -- aucun n'a trouvé

  ea := 1.0 / (1.0 + power(10.0, (rb - ra)::numeric / 400.0));
  -- coefficient plus élevé tant que le classement n'est pas stabilisé
  ka := case when ga < 10 then 40 else 24 end;
  kb := case when gb < 10 then 40 else 24 end;

  na := greatest(100, round(ra + ka * (sa - ea))::int);
  nb := greatest(100, round(rb + kb * ((1 - sa) - (1 - ea)))::int);

  insert into profiles (id, elo, elo_games) values (d.p1_id, na, ga + 1)
    on conflict (id) do update set elo = excluded.elo, elo_games = excluded.elo_games;
  insert into profiles (id, elo, elo_games) values (d.p2_id, nb, gb + 1)
    on conflict (id) do update set elo = excluded.elo, elo_games = excluded.elo_games;

  update duels set p1_elo = ra, p2_elo = rb,
                   p1_elo_delta = na - ra, p2_elo_delta = nb - rb
   where id = d.id;
end $$;

-- ---------- Record de la Course, par thème ----------
-- Appelée quand un joueur vient de terminer toute la suite. Le temps vient de
-- la base, jamais d'un calcul du téléphone.
create or replace function race_record_check(p_code text, p_id uuid)
returns void language plpgsql security definer as $$
declare d duels; v_ms int; v_words int; v_pseudo text; v_theme text; cur int;
begin
  select * into d from duels where id = upper(trim(p_code));
  if d.id is null or coalesce(d.kind,'duel') <> 'race' then return; end if;
  v_theme := d.race_theme;
  if v_theme is null then return; end if;          -- client trop ancien : pas de record

  if d.p1_id = p_id then
    if not coalesce(d.p1_won,false) then return; end if;
    v_ms := d.p1_ms; v_words := d.p1_tries; v_pseudo := d.p1_pseudo;
  elsif d.p2_id = p_id then
    if not coalesce(d.p2_won,false) then return; end if;
    v_ms := d.p2_ms; v_words := d.p2_tries; v_pseudo := d.p2_pseudo;
  else return;
  end if;
  if v_ms is null or v_ms <= 0 then return; end if;

  select ms into cur from race_records where theme = v_theme;
  if cur is null then
    insert into race_records (theme, player_id, pseudo, ms, words, at)
    values (v_theme, p_id, coalesce(nullif(trim(v_pseudo),''),'Anonyme'), v_ms, v_words, now())
    on conflict (theme) do nothing;
  elsif v_ms < cur then
    update race_records
       set player_id = p_id, pseudo = coalesce(nullif(trim(v_pseudo),''),'Anonyme'),
           ms = v_ms, words = v_words, at = now()
     where theme = v_theme and ms > v_ms;
  end if;
end $$;

-- ---------- Droits ----------
grant execute on function duel_create(uuid,text,int,text,text)            to anon, authenticated;
grant execute on function duel_join(text,uuid,text,int,text,text)         to anon, authenticated;
grant execute on function duel_get(text)                                  to anon, authenticated;
grant execute on function duel_report(text,uuid,int,int,boolean)          to anon, authenticated;
grant execute on function duel_rematch(text,uuid,text,int,text,text)      to anon, authenticated;
grant execute on function duel_emote(text,uuid,text)                      to anon, authenticated;
grant execute on function race_create(uuid,text,int,text,text)            to anon, authenticated;
grant execute on function race_create(uuid,text,int,text,text,text)       to anon, authenticated;
grant execute on function race_quick(uuid,text,int,text,text,text)        to anon, authenticated;
grant execute on function race_rematch(text,uuid,text,int,text,text,text) to anon, authenticated;
grant execute on function race_record_check(text,uuid)                    to anon, authenticated;
grant execute on function race_join(text,uuid,text,int,text)              to anon, authenticated;
grant execute on function race_rematch(text,uuid,text,int,text,text)      to anon, authenticated;
grant execute on function duel_quick(uuid,text,int,text,text)             to anon, authenticated;
grant execute on function race_quick(uuid,text,int,text,text)             to anon, authenticated;
grant execute on function mp_waiting(text)                                to anon, authenticated;
grant execute on function duel_moves(text,uuid,text)                      to anon, authenticated;
grant execute on function duel_apply_elo(text)                            to anon, authenticated;

-- ===================================================================
--  MODE DÉFENSE (multijoueur asynchrone)
--  Chaque joueur pose UN mot de défense. N'importe qui peut tenter de
--  le percer. Un attaquant n'a qu'une seule chance par version du mot :
--  s'il échoue, il doit attendre que le défenseur en change.
-- ===================================================================

create table if not exists defenses (
  player_id  uuid primary key,
  pseudo     text,
  level      int  default 1,
  badge      text,
  word       text not null,          -- obfusqué, comme les mots de duel
  wlen       int  not null,
  version    int  default 1,         -- incrémenté à chaque nouveau mot
  wins       int  default 0,         -- attaques repoussées
  losses     int  default 0,         -- fois où le mot est tombé
  broken     boolean default false,  -- vrai tant qu'un nouveau mot n'est pas posé
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);
create index if not exists defenses_active_idx on defenses (broken, updated_at);

-- Ajouts v1.38 : phrase d'accroche + note moyenne du mot posé.
-- « add column if not exists » garde le script rejouable sur une base déjà en service.
alter table defenses add column if not exists taunt      int default 0;   -- index 0-5 dans la liste côté client
alter table defenses add column if not exists rate_sum   int default 0;   -- somme des étoiles reçues
alter table defenses add column if not exists rate_count int default 0;   -- nombre de votes
-- Ajouts v1.39 : compteurs propres au MOT EN COURS. wins/losses restent
-- cumulés sur toute la carrière du joueur ; ceux-ci repartent à zéro à
-- chaque nouveau mot posé.
alter table defenses add column if not exists cur_wins   int default 0;
alter table defenses add column if not exists cur_losses int default 0;

-- Une ligne par tentative. Créée AU DÉMARRAGE de l'attaque : abandonner
-- en cours de route compte donc comme un échec, on ne peut pas réessayer.
create table if not exists defense_attacks (
  id           bigserial primary key,
  defender_id  uuid not null,
  attacker_id  uuid not null,
  attacker_pseudo text,
  version      int  not null,
  tries        int  default 0,
  won          boolean default false,
  done         boolean default false,
  seen         boolean default false,   -- le défenseur a-t-il vu le résultat ?
  created_at   timestamptz default now(),
  unique (defender_id, attacker_id, version)
);
create index if not exists defense_attacks_feed_idx
  on defense_attacks (defender_id, done, seen, created_at desc);
-- (placé APRÈS la création de la table : sur une base neuve, l'ordre inverse échouait)
alter table defense_attacks add column if not exists stars int default 0; -- note donnée par l'attaquant (0 = pas encore noté)

alter table defenses        enable row level security;
alter table defense_attacks enable row level security;
-- Aucune écriture directe : tout passe par les fonctions ci-dessous.

-- ---------- Poser (ou remplacer) son mot de défense ----------
-- L'ancienne signature à 6 arguments doit disparaître : la conserver à côté
-- de la nouvelle rendrait l'appel ambigu pour PostgreSQL.
drop function if exists defense_set(uuid, text, int, text, text, int);
create or replace function defense_set(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_word text, p_len int,
  p_taunt int default 0
) returns defenses language plpgsql security definer as $$
declare v_row defenses;
begin
  if p_len < 4 or p_len > 15 then raise exception 'longueur-invalide'; end if;

  insert into defenses (player_id, pseudo, level, badge, word, wlen, version, broken,
                        taunt, rate_sum, rate_count, updated_at)
  values (p_id, p_pseudo, p_level, p_badge, p_word, p_len, 1, false,
          greatest(0, least(coalesce(p_taunt,0), 6)), 0, 0, now())
  on conflict (player_id) do update
    set pseudo = excluded.pseudo, level = excluded.level, badge = excluded.badge,
        word = excluded.word, wlen = excluded.wlen,
        version = defenses.version + 1,     -- remet tous les attaquants à zéro
        broken = false, taunt = excluded.taunt,
        rate_sum = 0, rate_count = 0,       -- la note porte sur LE mot, pas sur le joueur
        cur_wins = 0, cur_losses = 0,       -- idem pour le palmarès du mot
        updated_at = now()
  returning * into v_row;
  return v_row;
end $$;

-- ---------- Ma défense ----------
create or replace function defense_mine(p_id uuid)
returns defenses language sql security definer stable as $$
  select * from defenses where player_id = p_id;
$$;

-- ---------- Cibles attaquables ----------
-- Le type de retour change (accroche + note) : PostgreSQL impose un drop.
-- On exclut sa propre défense, celles déjà tombées et non reposées, et
-- toutes celles qu'on a déjà tentées dans leur version courante.
drop function if exists defense_targets(uuid,int);
create or replace function defense_targets(p_id uuid, p_limit int default 20)
returns table (
  player_id uuid, pseudo text, level int, badge text,
  wlen int, version int, wins int, losses int,
  taunt int, rate_sum int, rate_count int, cur_wins int, cur_losses int
) language sql security definer stable as $$
  select d.player_id, d.pseudo, d.level, d.badge, d.wlen, d.version, d.wins, d.losses,
         d.taunt, d.rate_sum, d.rate_count, d.cur_wins, d.cur_losses
    from defenses d
   where d.player_id <> p_id
     and not d.broken
     and not exists (
       select 1 from defense_attacks a
        where a.defender_id = d.player_id
          and a.attacker_id = p_id
          and a.version = d.version
     )
   order by d.updated_at desc
   limit greatest(1, least(coalesce(p_limit, 20), 50));
$$;

-- ---------- Lancer une attaque ----------
-- Renvoie le mot à deviner. La tentative est enregistrée immédiatement :
-- quitter sans finir vaut échec, et interdit donc de réessayer.
drop function if exists defense_attack(uuid,uuid,text);
create or replace function defense_attack(p_id uuid, p_pseudo text, p_target uuid)
returns table (word text, wlen int, version int, pseudo text) language plpgsql security definer as $$
declare d defenses;
begin
  if p_id = p_target then raise exception 'soi-meme'; end if;
  select * into d from defenses where player_id = p_target for update;
  if d.player_id is null then raise exception 'introuvable'; end if;
  if d.broken then raise exception 'defense-tombee'; end if;

  begin
    insert into defense_attacks (defender_id, attacker_id, attacker_pseudo, version)
    values (p_target, p_id, p_pseudo, d.version);
  exception when unique_violation then
    raise exception 'deja-tente';
  end;

  return query select d.word, d.wlen, d.version, d.pseudo;
end $$;

-- ---------- Résultat d'une attaque ----------
-- (le type de retour a changé en v2.8 : sans ce drop, rejouer le script échouait)
drop function if exists defense_report(uuid,uuid,int,int,boolean);
create or replace function defense_report(
  p_id uuid, p_target uuid, p_version int, p_tries int, p_won boolean
) returns void language plpgsql security definer as $$
declare v_done boolean;
begin
  select done into v_done from defense_attacks
   where defender_id = p_target and attacker_id = p_id and version = p_version;
  if v_done is null then raise exception 'introuvable'; end if;
  if v_done then return; end if;                 -- déjà comptabilisé

  update defense_attacks
     set tries = p_tries, won = p_won, done = true
   where defender_id = p_target and attacker_id = p_id and version = p_version;

  if p_won then
    update defenses set losses = losses + 1, cur_losses = cur_losses + 1,
                        broken = true, updated_at = now()
     where player_id = p_target and version = p_version;
  else
    update defenses set wins = wins + 1, cur_wins = cur_wins + 1
     where player_id = p_target and version = p_version;
  end if;
end $$;

-- ---------- Noter le mot que l'on vient d'attaquer ----------
-- Une seule note par attaquant et par version du mot : on ne peut pas
-- gonfler ni saboter une note en votant plusieurs fois. La note porte sur
-- LE MOT (elle repart à zéro quand le défenseur en change).
create or replace function defense_rate(p_id uuid, p_target uuid, p_version int, p_stars int)
returns void language plpgsql security definer as $$
declare v_old int; v_new int;
begin
  v_new := greatest(1, least(coalesce(p_stars,0), 5));
  select stars into v_old from defense_attacks
   where defender_id = p_target and attacker_id = p_id and version = p_version and done;
  if v_old is null then return; end if;          -- il faut avoir réellement attaqué
  update defense_attacks set stars = v_new
   where defender_id = p_target and attacker_id = p_id and version = p_version;
  update defenses
     set rate_sum   = rate_sum   + v_new - coalesce(v_old,0),
         rate_count = rate_count + (case when coalesce(v_old,0) = 0 then 1 else 0 end)
   where player_id = p_target and version = p_version;
end $$;

-- ---------- Journal des attaques subies ----------
-- Le type de retour change (note donnée) : drop nécessaire.
drop function if exists defense_feed(uuid, int);
create or replace function defense_feed(p_id uuid, p_limit int default 15)
returns table (
  attacker_pseudo text, tries int, won boolean, seen boolean, stars int, created_at timestamptz
) language sql security definer stable as $$
  select a.attacker_pseudo, a.tries, a.won, a.seen, a.stars, a.created_at
    from defense_attacks a
   where a.defender_id = p_id and a.done
   order by a.created_at desc
   limit greatest(1, least(coalesce(p_limit, 15), 50));
$$;

-- ---------- Marquer le journal comme lu ----------
create or replace function defense_seen(p_id uuid)
returns void language sql security definer as $$
  update defense_attacks set seen = true
   where defender_id = p_id and done and not seen;
$$;

grant execute on function defense_mine(uuid)                        to anon, authenticated;
grant execute on function defense_set(uuid,text,int,text,text,int,int) to anon, authenticated;
grant execute on function defense_targets(uuid,int)                 to anon, authenticated;
grant execute on function defense_attack(uuid,text,uuid)            to anon, authenticated;
grant execute on function defense_report(uuid,uuid,int,int,boolean) to anon, authenticated;
grant execute on function defense_feed(uuid,int)                    to anon, authenticated;
grant execute on function defense_rate(uuid,uuid,int,int)           to anon, authenticated;
grant execute on function defense_seen(uuid)                        to anon, authenticated;

-- =====================================================================
-- SUGGESTIONS DE PERSONNAGES (v1.43)
-- N'importe qui peut proposer un personnage ; rien n'apparaît dans le jeu
-- tant qu'un administrateur ne l'a pas approuvé. Le texte soumis est donc
-- invisible des autres joueurs jusqu'à validation — c'est ce qui rend la
-- fonctionnalité sûre sans modération automatique.
-- =====================================================================

-- Qui peut valider. À remplir UNE FOIS à la main depuis la console
-- Supabase avec l'identifiant de profil du propriétaire du jeu :
--   insert into app_admins(player_id) values ('<ton-uuid-de-profil>');
create table if not exists app_admins (
  player_id uuid primary key,
  created_at timestamptz default now()
);

create table if not exists perso_suggestions (
  id          bigserial primary key,
  name        text not null,          -- déjà normalisé côté client : A-Z, 4 à 15
  note        text not null,          -- la notice proposée
  author_id   uuid,
  author_pseudo text,
  status      text default 'pending', -- pending | approved | rejected
  created_at  timestamptz default now(),
  reviewed_at timestamptz
);
create index if not exists perso_sugg_status_idx on perso_suggestions (status, created_at);

-- v1.44 : les suggestions couvrent désormais TOUS les thèmes, pas seulement
-- les personnages. « theme » vaut persos | prenoms | maladies | villes.
alter table perso_suggestions add column if not exists theme text default 'persos';
-- les propositions créées AVANT cette version n'ont pas de thème : on les
-- rattache aux personnages, seul thème qui existait alors
update perso_suggestions set theme = 'persos' where theme is null or btrim(theme) = '';
drop index if exists perso_sugg_name_idx;   -- remplacé : l'unicité est par thème
create unique index if not exists perso_sugg_theme_name_idx
  on perso_suggestions (theme, name)
  where status <> 'rejected';         -- pas deux fois le même dans un thème donné

alter table perso_suggestions enable row level security;
alter table app_admins        enable row level security;

create or replace function is_admin(p_id uuid) returns boolean
language sql security definer stable as $$
  select exists(select 1 from app_admins where player_id = p_id);
$$;

-- Proposer un personnage. Rejeté si déjà proposé ou déjà en jeu (le client
-- vérifie la liste existante avant d'appeler).
-- l'ancienne signature à 4 arguments doit disparaître, sinon un appel à
-- 4 arguments devient ambigu avec la nouvelle (dont le 5e a un défaut)
drop function if exists perso_suggest(uuid, text, text, text);
create or replace function perso_suggest(
  p_id uuid, p_pseudo text, p_name text, p_note text, p_theme text default 'persos'
) returns text language plpgsql security definer as $$
declare v_name text; v_note text; v_theme text;
begin
  v_theme := lower(btrim(coalesce(p_theme, 'persos')));
  if v_theme not in ('persos','prenoms','maladies','villes') then return 'theme-invalide'; end if;
  v_name := upper(regexp_replace(coalesce(p_name,''), '[^A-Za-z]', '', 'g'));
  v_note := btrim(coalesce(p_note,''));
  if length(v_name) < 4 or length(v_name) > 15 then return 'nom-invalide'; end if;
  -- une notice s'impose là où le jeu en affiche une ; ailleurs elle reste
  -- possible mais facultative
  if v_theme in ('persos','prenoms','villes') then
    if length(v_note) < 15 or length(v_note) > 300 then return 'note-invalide'; end if;
  elsif length(v_note) > 300 then
    return 'note-invalide';
  end if;
  if exists(select 1 from perso_suggestions
             where theme = v_theme and name = v_name and status <> 'rejected') then return 'deja-propose'; end if;
  -- garde-fou anti-spam : 5 propositions en attente par personne au maximum
  if (select count(*) from perso_suggestions
       where author_id = p_id and status = 'pending') >= 5 then return 'trop-de-propositions'; end if;
  insert into perso_suggestions(theme, name, note, author_id, author_pseudo)
  values (v_theme, v_name, v_note, p_id, p_pseudo);
  return 'ok';
end $$;

-- Ce que le jeu charge au démarrage : uniquement l'approuvé.
drop function if exists perso_approved();
create or replace function perso_approved()
returns table (theme text, name text, note text) language sql security definer stable as $$
  select s.theme, s.name, s.note from perso_suggestions s
   where s.status = 'approved' order by s.theme, s.name;
$$;

-- Réservé aux administrateurs.
drop function if exists perso_pending(uuid);
create or replace function perso_pending(p_id uuid)
returns table (id bigint, theme text, name text, note text, author_pseudo text, created_at timestamptz)
language sql security definer stable as $$
  select s.id, s.theme, s.name, s.note, s.author_pseudo, s.created_at
    from perso_suggestions s
   where s.status = 'pending' and is_admin(p_id)
   order by s.created_at
   limit 100;
$$;

-- L'administrateur corrige une proposition avant de l'approuver : faute de
-- frappe dans le nom, notice à reformuler, mauvais thème.
create or replace function perso_edit(
  p_id uuid, p_sugg bigint, p_name text, p_note text, p_theme text
) returns text language plpgsql security definer as $$
declare v_name text; v_note text; v_theme text;
begin
  if not is_admin(p_id) then return 'refuse'; end if;
  v_theme := lower(btrim(coalesce(p_theme, 'persos')));
  if v_theme not in ('persos','prenoms','maladies','villes') then return 'theme-invalide'; end if;
  v_name := upper(regexp_replace(coalesce(p_name,''), '[^A-Za-z]', '', 'g'));
  v_note := btrim(coalesce(p_note,''));
  if length(v_name) < 4 or length(v_name) > 15 then return 'nom-invalide'; end if;
  if length(v_note) > 300 then return 'note-invalide'; end if;
  if exists(select 1 from perso_suggestions
             where theme = v_theme and name = v_name and status <> 'rejected'
               and id <> p_sugg) then return 'deja-propose'; end if;
  update perso_suggestions set theme = v_theme, name = v_name, note = v_note
   where id = p_sugg and status = 'pending';
  if not found then return 'introuvable'; end if;
  return 'ok';
end $$;

create or replace function perso_review(p_id uuid, p_sugg bigint, p_approve boolean)
returns text language plpgsql security definer as $$
begin
  if not is_admin(p_id) then return 'refuse'; end if;
  update perso_suggestions
     set status = case when p_approve then 'approved' else 'rejected' end,
         reviewed_at = now()
   where id = p_sugg and status = 'pending';
  if not found then return 'introuvable'; end if;
  return 'ok';
end $$;

-- Permet au client de savoir s'il doit afficher l'écran de validation.
create or replace function perso_is_admin(p_id uuid) returns boolean
language sql security definer stable as $$ select is_admin(p_id); $$;

grant execute on function perso_suggest(uuid,text,text,text,text) to anon, authenticated;
grant execute on function perso_edit(uuid,bigint,text,text,text)  to anon, authenticated;
grant execute on function perso_approved()                   to anon, authenticated;
grant execute on function perso_pending(uuid)                to anon, authenticated;
grant execute on function perso_review(uuid,bigint,boolean)  to anon, authenticated;
grant execute on function perso_is_admin(uuid)               to anon, authenticated;

-- =====================================================================
-- MESURE D'AUDIENCE (v1.50)
--
-- Choix de conception : on stocke des COMPTEURS AGRÉGÉS PAR JOUR, jamais
-- des événements bruts. Conséquences :
--   • aucun identifiant, aucune adresse IP, aucun horodatage précis —
--     rien qui permette de suivre une personne ;
--   • volume dérisoire (~30 lignes par jour) : tient sans souci dans
--     l'offre gratuite, contrairement à une table d'événements ;
--   • mesure strictement interne et anonyme, ce qui la rapproche des
--     conditions d'exemption de consentement de la CNIL (à faire
--     confirmer : je ne suis pas juriste).
--
-- L'unicité par jour est assurée CÔTÉ CLIENT : le navigateur n'envoie
-- « visite » qu'une fois par journée. On compte donc des visiteurs
-- uniques sans jamais transmettre qui que ce soit.
-- =====================================================================

create table if not exists stats_daily (
  jour   date not null,
  cle    text not null,
  valeur int  not null default 0,
  primary key (jour, cle)
);
alter table stats_daily enable row level security;

-- Incrément anonyme. Aucun paramètre identifiant : c'est volontaire.
create or replace function stats_ping(p_cle text)
returns void language plpgsql security definer as $$
declare v_cle text;
begin
  -- liste blanche : empêche de créer des clés arbitraires depuis le client
  v_cle := lower(btrim(coalesce(p_cle, '')));
  if v_cle !~ '^(visite|nouveau|fidele|installe|partie:[a-z]{1,12}|gagne:[a-z]{1,12}|mode:[a-z]{1,12})$'
    then return; end if;

  insert into stats_daily (jour, cle, valeur)
  values (current_date, v_cle, 1)
  on conflict (jour, cle) do update set valeur = stats_daily.valeur + 1;
end $$;

-- Lecture réservée à l'administrateur.
drop function if exists stats_read(uuid,int);
create or replace function stats_read(p_id uuid, p_jours int default 30)
returns table (jour date, cle text, valeur int)
language sql security definer stable as $$
  select s.jour, s.cle, s.valeur
    from stats_daily s
   where is_admin(p_id)
     and s.jour >= current_date - greatest(1, least(coalesce(p_jours, 30), 365))
   order by s.jour desc, s.cle;
$$;

grant execute on function stats_ping(text)     to anon, authenticated;
grant execute on function stats_read(uuid,int) to anon, authenticated;

-- =====================================================================
-- v1.51 — Portée d'un mot approuvé
--
-- Un mot peut entrer dans le jeu de deux façons :
--   • « tirable »   : il peut sortir comme réponse ET être proposé ;
--   • « accepte »   : on a seulement le droit de le taper.
-- Utile pour les variantes et les formes composées (BOBMARLEY à côté de
-- MARLEY) qu'on veut accepter sans jamais les tirer, faute de notice.
-- =====================================================================

alter table perso_suggestions add column if not exists portee text default 'tirable';
update perso_suggestions set portee = 'tirable' where portee is null or btrim(portee) = '';

drop function if exists perso_approved();
create or replace function perso_approved()
returns table (theme text, name text, note text, portee text)
language sql security definer stable as $$
  select s.theme, s.name, s.note, coalesce(s.portee, 'tirable')
    from perso_suggestions s
   where s.status = 'approved' order by s.theme, s.name;
$$;

drop function if exists perso_pending(uuid);
create or replace function perso_pending(p_id uuid)
returns table (id bigint, theme text, name text, note text, portee text,
               author_pseudo text, created_at timestamptz)
language sql security definer stable as $$
  select s.id, s.theme, s.name, s.note, coalesce(s.portee, 'tirable'),
         s.author_pseudo, s.created_at
    from perso_suggestions s
   where s.status = 'pending' and is_admin(p_id)
   order by s.created_at
   limit 100;
$$;

-- perso_edit gagne la portée
drop function if exists perso_edit(uuid, bigint, text, text, text);
create or replace function perso_edit(
  p_id uuid, p_sugg bigint, p_name text, p_note text, p_theme text,
  p_portee text default 'tirable'
) returns text language plpgsql security definer as $$
declare v_name text; v_note text; v_theme text; v_portee text;
begin
  if not is_admin(p_id) then return 'refuse'; end if;
  v_theme := lower(btrim(coalesce(p_theme, 'persos')));
  if v_theme not in ('persos','prenoms','maladies','villes') then return 'theme-invalide'; end if;
  v_portee := lower(btrim(coalesce(p_portee, 'tirable')));
  if v_portee not in ('tirable','accepte') then v_portee := 'tirable'; end if;
  v_name := upper(regexp_replace(coalesce(p_name,''), '[^A-Za-z]', '', 'g'));
  v_note := btrim(coalesce(p_note,''));
  if length(v_name) < 4 or length(v_name) > 15 then return 'nom-invalide'; end if;
  if length(v_note) > 300 then return 'note-invalide'; end if;
  -- un mot seulement acceptable n'a pas besoin de notice : il ne sortira jamais
  if v_portee = 'tirable' and v_theme in ('persos','prenoms','villes') and length(v_note) < 15 then
    return 'note-requise';
  end if;
  if exists(select 1 from perso_suggestions
             where theme = v_theme and name = v_name and status <> 'rejected'
               and id <> p_sugg) then return 'deja-propose'; end if;
  update perso_suggestions set theme = v_theme, name = v_name, note = v_note, portee = v_portee
   where id = p_sugg and status = 'pending';
  if not found then return 'introuvable'; end if;
  return 'ok';
end $$;

grant execute on function perso_edit(uuid,bigint,text,text,text,text) to anon, authenticated;

-- =====================================================================
-- v1.51 — Présence avant le choix du mot (duel)
--
-- Celui qui rejoint saisit le code ET son mot dans le même formulaire :
-- tant qu'il n'a pas validé, le créateur ne voit rien et attend à l'aveugle.
-- On enregistre donc le simple fait que quelqu'un a saisi un code valide.
-- =====================================================================

alter table duels add column if not exists knock_at     timestamptz;
alter table duels add column if not exists knock_pseudo text;

-- Appelé dès qu'un code valide est saisi, avant même le choix du mot.
create or replace function duel_knock(p_code text, p_pseudo text)
returns void language plpgsql security definer as $$
begin
  update duels
     set knock_at = now(), knock_pseudo = left(coalesce(p_pseudo,''), 24)
   where id = upper(btrim(p_code))
     and status = 'waiting'          -- inutile si la partie a déjà commencé
     and p2_id is null;
end $$;

grant execute on function duel_knock(text,text) to anon, authenticated;

-- =====================================================================
-- v1.51 — Distinction débutant / habitué dans la mesure d'audience
-- Aucun niveau ni nombre de parties n'est transmis : seulement lequel des
-- deux compartiments la visite du jour rejoint (même seuil que l'invitation
-- à sauvegarder son compte).
-- =====================================================================
drop function if exists stats_ping(text);
create or replace function stats_ping(p_cle text)
returns void language plpgsql security definer as $$
declare v_cle text;
begin
  v_cle := lower(btrim(coalesce(p_cle, '')));
  if v_cle !~ '^(visite|nouveau|fidele|installe|habitue|debutant|partie:[a-z]{1,12}|gagne:[a-z]{1,12}|mode:[a-z]{1,12})$'
    then return; end if;

  insert into stats_daily (jour, cle, valeur)
  values (current_date, v_cle, 1)
  on conflict (jour, cle) do update set valeur = stats_daily.valeur + 1;
end $$;

grant execute on function stats_ping(text) to anon, authenticated;

-- =====================================================================
-- v1.52.1 — Rattrapage ponctuel
-- Si un rapport d'attaque a échoué silencieusement (connexion coupée au
-- mauvais moment), une attaque marquée gagnée dans defense_attacks pouvait
-- ne jamais avoir fait passer "broken" à vrai sur la défense visée.
-- Sans risque à rejouer : ne touche que les incohérences réelles.
-- =====================================================================
update defenses d
   set broken = true
  from defense_attacks a
 where a.defender_id = d.player_id
   and a.version = d.version
   and a.won = true
   and a.done = true
   and d.broken = false;

-- =====================================================================
-- v1.53 — Mode Mémorisation : classement des records
--
-- Le record est le temps d'affichage LE PLUS BAS atteint : plus il est
-- petit, plus le joueur a mémorisé vite. Une seule ligne par joueur, on
-- ne garde que son meilleur.
-- =====================================================================

create table if not exists memo_records (
  player_id uuid primary key,
  pseudo    text,
  secondes  int not null,          -- temps d'affichage atteint (2 = parfait)
  reussites int default 0,
  at        timestamptz default now()
);
alter table memo_records enable row level security;
drop policy if exists "lecture memo" on memo_records;
create policy "lecture memo" on memo_records for select using (true);

-- Enregistre un record. Ne remplace que si le nouveau temps est MEILLEUR
-- (donc plus petit) : on ne perd jamais son meilleur score en rejouant.
create or replace function memo_record(
  p_id uuid, p_pseudo text, p_sec int, p_reussites int
) returns void language plpgsql security definer as $$
begin
  if p_sec is null or p_sec < 2 or p_sec > 60 then return; end if;
  insert into memo_records (player_id, pseudo, secondes, reussites, at)
  values (p_id, left(coalesce(p_pseudo,'Anonyme'), 24), p_sec, greatest(0, coalesce(p_reussites,0)), now())
  on conflict (player_id) do update
    set pseudo    = excluded.pseudo,
        secondes  = least(memo_records.secondes, excluded.secondes),
        reussites = greatest(memo_records.reussites, excluded.reussites),
        at        = now();
end $$;

-- Classement : les plus bas temps d'abord, départagés par le nombre de
-- réussites puis par l'ancienneté du record.
drop function if exists memo_top(int);
create or replace function memo_top(p_limit int default 20)
returns table (pseudo text, secondes int, reussites int, at timestamptz)
language sql security definer stable as $$
  select m.pseudo, m.secondes, m.reussites, m.at
    from memo_records m
   order by m.secondes asc, m.reussites desc, m.at asc
   limit greatest(1, least(coalesce(p_limit, 20), 50));
$$;

grant execute on function memo_record(uuid,text,int,int) to anon, authenticated;
grant execute on function memo_top(int)                  to anon, authenticated;

-- =====================================================================
-- v2.1 — Battle Royale : 4 joueurs, 4 manches
--
-- Une salle contient jusqu'à 4 joueurs. Les mots des 4 manches sont tirés
-- à la CRÉATION et stockés : tous les joueurs affrontent la même série,
-- personne ne peut tirer un mot plus facile qu'un autre.
-- Les places vides sont comblées par des fantômes déterministes, calculés
-- à partir du code de salle — ils jouent donc pareil pour tout le monde.
-- =====================================================================

create table if not exists royale_rooms (
  id          text primary key,
  status      text default 'waiting',    -- waiting | playing | done
  is_public   boolean default false,
  words       text[] not null,           -- les 4 mots, fixés dès la création
  manche      int default 0,             -- manche en cours (0 = pas commencé)
  manche_at   timestamptz,               -- début de la manche courante
  created_at  timestamptz default now(),
  started_at  timestamptz
);
alter table royale_rooms enable row level security;
drop policy if exists "lecture salles" on royale_rooms;
create policy "lecture salles" on royale_rooms for select using (true);

create table if not exists royale_players (
  room_id   text references royale_rooms(id) on delete cascade,
  player_id uuid,
  pseudo    text,
  level     int default 1,
  badge     text,
  fantome   boolean default false,
  scores    int[] default '{0,0,0,0}',
  total     int default 0,
  joined_at timestamptz default now(),
  primary key (room_id, player_id)
);
alter table royale_players enable row level security;
drop policy if exists "lecture joueurs" on royale_players;
create policy "lecture joueurs" on royale_players for select using (true);

create index if not exists royale_attente_idx on royale_rooms (status, is_public, created_at);

-- Inscrit un joueur dans une salle (ou met à jour son profil s'il y est déjà).
create or replace function royale_inscrire(
  p_room text, p_id uuid, p_pseudo text, p_level int, p_badge text
) returns void language sql security definer as $$
  insert into royale_players (room_id, player_id, pseudo, level, badge)
  values (p_room, p_id, left(coalesce(p_pseudo,'Anonyme'),24), coalesce(p_level,1), p_badge)
  on conflict (room_id, player_id) do update
    set pseudo = excluded.pseudo, level = excluded.level, badge = excluded.badge;
$$;

-- Crée une salle. Les 4 mots sont fournis par le client (tirés dans son
-- dictionnaire) puis figés ici pour toute la partie.
create or replace function royale_create(
  p_id uuid, p_pseudo text, p_level int, p_badge text,
  p_words text[], p_public boolean
) returns text language plpgsql security definer as $$
declare v_code text; v_essais int := 0;
begin
  if array_length(p_words, 1) <> 4 then raise exception 'mots-invalides'; end if;
  loop
    v_code := upper(substr(md5(random()::text), 1, 4));
    exit when not exists (select 1 from royale_rooms where id = v_code);
    v_essais := v_essais + 1;
    if v_essais > 30 then raise exception 'code-indisponible'; end if;
  end loop;

  insert into royale_rooms (id, status, is_public, words)
  values (v_code, 'waiting', coalesce(p_public, false), p_words);
  perform royale_inscrire(v_code, p_id, p_pseudo, p_level, p_badge);
  return v_code;
end $$;

-- Partie rapide : rejoint la salle publique en attente la plus ancienne,
-- sinon en ouvre une nouvelle. Évite de laisser des joueurs seuls.
create or replace function royale_quick(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_words text[]
) returns text language plpgsql security definer as $$
declare v_code text;
begin
  select r.id into v_code
    from royale_rooms r
   where r.status = 'waiting' and r.is_public
     and r.created_at > now() - interval '3 minutes'
     and (select count(*) from royale_players p where p.room_id = r.id and not p.fantome) < 4
   order by r.created_at asc
   limit 1
     for update skip locked;

  if v_code is null then
    return royale_create(p_id, p_pseudo, p_level, p_badge, p_words, true);
  end if;
  perform royale_inscrire(v_code, p_id, p_pseudo, p_level, p_badge);
  return v_code;
end $$;

-- Rejoindre par code. Refuse une salle pleine ou déjà lancée.
create or replace function royale_join(
  p_code text, p_id uuid, p_pseudo text, p_level int, p_badge text
) returns text language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); v_statut text; v_nb int;
begin
  select status into v_statut from royale_rooms where id = v_code;
  if v_statut is null then return 'introuvable'; end if;
  if v_statut <> 'waiting' then
    -- déjà dedans ? on le laisse revenir après une déconnexion
    if exists (select 1 from royale_players where room_id = v_code and player_id = p_id)
      then return 'ok'; end if;
    return 'commencee';
  end if;
  select count(*) into v_nb from royale_players where room_id = v_code and not fantome;
  if v_nb >= 4 and not exists (select 1 from royale_players where room_id = v_code and player_id = p_id)
    then return 'pleine'; end if;
  perform royale_inscrire(v_code, p_id, p_pseudo, p_level, p_badge);
  return 'ok';
end $$;

grant execute on function royale_inscrire(text,uuid,text,int,text)      to anon, authenticated;
grant execute on function royale_create(uuid,text,int,text,text[],boolean) to anon, authenticated;
grant execute on function royale_quick(uuid,text,int,text,text[])       to anon, authenticated;
grant execute on function royale_join(text,uuid,text,int,text)          to anon, authenticated;

-- Lance la partie et comble les places vides par des fantômes.
-- Leur identifiant dérive du code de salle : ils sont donc identiques pour
-- tous les joueurs, et rejouer le même code redonne les mêmes adversaires.
create or replace function royale_start(p_code text)
returns void language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); v_nb int; i int;
        v_noms text[] := array['Ombre','Écho','Mirage','Spectre'];
begin
  if not exists (select 1 from royale_rooms where id = v_code and status = 'waiting')
    then return; end if;

  select count(*) into v_nb from royale_players where room_id = v_code;
  i := 0;
  while v_nb < 4 loop
    i := i + 1;
    insert into royale_players (room_id, player_id, pseudo, level, badge, fantome)
    values (v_code,
            -- uuid stable, dérivé du code : même salle = mêmes fantômes
            md5(v_code || ':fantome:' || i)::uuid,
            v_noms[i] || ' 🤖', 1 + (i * 2), '🤖', true)
    on conflict do nothing;
    v_nb := v_nb + 1;
  end loop;

  update royale_rooms
     set status = 'playing', manche = 1, started_at = now(), manche_at = now()
   where id = v_code;
end $$;

-- Enregistre le score d'une manche. Le barème est calculé ICI, jamais côté
-- client : personne ne peut s'attribuer un score arbitraire.
create or replace function royale_report(
  p_code text, p_id uuid, p_manche int, p_essais int, p_ms int, p_won boolean
) returns void language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); v_pts int := 0; v_sc int[];
begin
  if p_manche < 1 or p_manche > 4 then return; end if;
  if p_won then
    -- 100 de base, −15 par essai supplémentaire, bonus de rapidité jusqu'à 30
    v_pts := greatest(10, 100 - (greatest(1, coalesce(p_essais,6)) - 1) * 15)
           + greatest(0, 30 - (coalesce(p_ms, 90000) / 3000));
  end if;
  select scores into v_sc from royale_players where room_id = v_code and player_id = p_id;
  if v_sc is null then return; end if;
  v_sc[p_manche] := v_pts;
  update royale_players
     set scores = v_sc,
         total  = coalesce(v_sc[1],0)+coalesce(v_sc[2],0)+coalesce(v_sc[3],0)+coalesce(v_sc[4],0)
   where room_id = v_code and player_id = p_id;
end $$;

-- État complet de la salle : une seule requête pour tout l'écran.
-- drop nécessaire : la structure de sortie est retravaillée plus loin dans
-- ce script (v2.2 puis v2.3), et PostgreSQL refuse de changer les colonnes
-- d'une fonction à résultats multiples sans passer par un drop explicite.
drop function if exists royale_state(text);
create or replace function royale_state(p_code text)
returns table (
  id text, status text, is_public boolean, words text[], manche int,
  manche_at timestamptz,
  player_id uuid, pseudo text, level int, badge text, fantome boolean,
  scores int[], total int
) language sql security definer stable as $$
  select r.id, r.status, r.is_public, r.words, r.manche, r.manche_at,
         p.player_id, p.pseudo, p.level, p.badge, p.fantome, p.scores, p.total
    from royale_rooms r
    join royale_players p on p.room_id = r.id
   where r.id = upper(btrim(p_code))
   order by p.total desc, p.joined_at asc;
$$;

grant execute on function royale_start(text)                            to anon, authenticated;
grant execute on function royale_report(text,uuid,int,int,int,boolean)  to anon, authenticated;
grant execute on function royale_next(text)                             to anon, authenticated;
grant execute on function royale_state(text)                            to anon, authenticated;

-- Score des fantômes pour une manche. Déterministe : dérivé du code de
-- salle, de la manche et de l'identifiant du fantôme. Calculé côté serveur
-- pour que personne ne puisse l'influencer, et rejouable sans effet double.
create or replace function royale_ghosts(p_code text, p_manche int)
returns void language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); r record; v_h int; v_pts int; v_sc int[];
begin
  if p_manche < 1 or p_manche > 4 then return; end if;
  for r in select player_id, scores from royale_players
            where room_id = v_code and fantome loop
    -- empreinte stable -> 0..99
    v_h := ('x' || substr(md5(v_code || p_manche::text || r.player_id::text), 1, 8))::bit(32)::bigint % 100;
    -- un fantôme réussit 3 fois sur 4, avec un niveau plausible
    if v_h < 75 then
      v_pts := 40 + (v_h % 60);      -- 40..99 : correct sans être imbattable
    else
      v_pts := 0;                     -- il a raté sa manche
    end if;
    v_sc := r.scores;
    if v_sc[p_manche] is null or v_sc[p_manche] = 0 then
      v_sc[p_manche] := v_pts;
      update royale_players
         set scores = v_sc,
             total  = coalesce(v_sc[1],0)+coalesce(v_sc[2],0)+coalesce(v_sc[3],0)+coalesce(v_sc[4],0)
       where room_id = v_code and player_id = r.player_id;
    end if;
  end loop;
end $$;

grant execute on function royale_ghosts(text,int) to anon, authenticated;

-- =====================================================================
-- v2.2 — Battle Royale : synchronisation réelle des manches, détails de
-- performance, et messages entre joueurs.
--
-- PROBLÈME CORRIGÉ : rien n'empêchait un joueur de faire avancer la manche
-- pour tout le monde pendant que d'autres jouaient encore. La manche
-- n'avance désormais QUE lorsque tous les vrais joueurs ont terminé, ou
-- que le délai commun (manche_at + 90 s) est écoulé — jamais sur un simple
-- clic d'un joueur.
-- =====================================================================

-- -1 = pas encore joué cette manche (distinct d'un score de 0 = manche ratée)
alter table royale_players alter column scores set default '{-1,-1,-1,-1}';
update royale_players set scores = '{-1,-1,-1,-1}' where scores = '{0,0,0,0}' and total = 0;

alter table royale_players add column if not exists essais  int[] default '{0,0,0,0}';
alter table royale_players add column if not exists temps_ms int[] default '{0,0,0,0}';

-- Dernier message envoyé par un joueur : un seul en mémoire, avec sa date,
-- pour qu'un client puisse ignorer ceux déjà vus sans historique à charger.
alter table royale_players add column if not exists emote text;
alter table royale_players add column if not exists emote_at timestamptz;

drop function if exists royale_report(text,uuid,int,int,int,boolean);
create or replace function royale_report(
  p_id uuid, p_code text, p_manche int, p_essais int, p_ms int, p_won boolean
) returns void language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); v_pts int := 0; v_sc int[]; v_es int[]; v_tp int[];
begin
  if p_manche < 1 or p_manche > 4 then return; end if;
  if p_won then
    v_pts := greatest(10, 100 - (greatest(1, coalesce(p_essais,6)) - 1) * 15)
           + greatest(0, 30 - (coalesce(p_ms, 90000) / 3000));
  end if;
  select scores, essais, temps_ms into v_sc, v_es, v_tp
    from royale_players where room_id = v_code and player_id = p_id;
  if v_sc is null then return; end if;
  v_sc[p_manche] := v_pts; v_es[p_manche] := coalesce(p_essais,6); v_tp[p_manche] := coalesce(p_ms,90000);
  update royale_players
     set scores = v_sc, essais = v_es, temps_ms = v_tp,
         total  = (select sum(x) from unnest(v_sc) x where x > 0)
   where room_id = v_code and player_id = p_id;
  perform royale_avancer(v_code);
end $$;

-- Comble les fantômes n'ayant pas encore de score pour cette manche.
drop function if exists royale_ghosts(text,int);
create or replace function royale_ghosts_manche(p_code text, p_manche int)
returns void language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); r record; v_h int; v_pts int;
        v_sc int[]; v_es int[]; v_tp int[];
begin
  for r in select player_id, scores, essais, temps_ms from royale_players
            where room_id = v_code and fantome and scores[p_manche] = -1 loop
    v_h := ('x' || substr(md5(v_code || p_manche::text || r.player_id::text), 1, 8))::bit(32)::bigint % 100;
    v_sc := r.scores; v_es := r.essais; v_tp := r.temps_ms;
    if v_h < 75 then
      v_es[p_manche] := 2 + (v_h % 4); v_tp[p_manche] := 20000 + (v_h % 50) * 1000;
      v_pts := greatest(10, 100 - (v_es[p_manche]-1)*15) + greatest(0, 30 - v_tp[p_manche]/3000);
    else
      v_es[p_manche] := 6; v_tp[p_manche] := 90000; v_pts := 0;
    end if;
    v_sc[p_manche] := v_pts;
    update royale_players
       set scores = v_sc, essais = v_es, temps_ms = v_tp,
           total  = (select sum(x) from unnest(v_sc) x where x > 0)
     where room_id = v_code and player_id = r.player_id;
  end loop;
end $$;

-- Fait avancer la manche SI ELLE DOIT avancer : tous les vrais joueurs ont
-- un score, ou le temps commun est écoulé. Verrou explicite pour qu'un
-- appel simultané de plusieurs clients ne fasse jamais sauter une manche.
create or replace function royale_avancer(p_code text)
returns void language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); v_m int; v_at timestamptz;
        v_restants int; v_dus boolean;
begin
  select manche, manche_at into v_m, v_at
    from royale_rooms where id = v_code and status = 'playing'
    for update;                              -- sérialise les appels concurrents
  if v_m is null then return; end if;

  select count(*) into v_restants from royale_players
   where room_id = v_code and not fantome and scores[v_m] = -1;
  v_dus := (v_restants = 0) or (v_at is not null and now() > v_at + interval '90 seconds');
  if not v_dus then return; end if;

  perform royale_ghosts_manche(v_code, v_m);
  if v_m >= 4 then
    update royale_rooms set status = 'done' where id = v_code and manche = v_m;
  else
    update royale_rooms set manche = v_m + 1, manche_at = now() where id = v_code and manche = v_m;
  end if;
end $$;

-- Un joueur peut forcer la vérification (utile si tout le monde a fini
-- mais que personne n'a émis d'écriture depuis) : même règle, pas de
-- passage en force possible.
create or replace function royale_check(p_code text)
returns void language sql security definer as $$
  select royale_avancer(p_code);
$$;

-- Émote : un seul message vivant par joueur, horodaté. Whitelist stricte,
-- comme pour la mesure d'audience — jamais de texte libre.
create or replace function royale_emote(p_code text, p_id uuid, p_emote text)
returns void language plpgsql security definer as $$
begin
  if p_emote !~ '^(gg|bravo|vite|oups|lol|coeur|feu|deception)$' then return; end if;
  update royale_players set emote = p_emote, emote_at = now()
   where room_id = upper(btrim(p_code)) and player_id = p_id;
end $$;

drop function if exists royale_state(text);
create or replace function royale_state(p_code text)
returns table (
  id text, status text, is_public boolean, words text[], manche int, manche_at timestamptz,
  player_id uuid, pseudo text, level int, badge text, fantome boolean,
  scores int[], essais int[], temps_ms int[], total int, emote text, emote_at timestamptz
) language sql security definer stable as $$
  select r.id, r.status, r.is_public, r.words, r.manche, r.manche_at,
         p.player_id, p.pseudo, p.level, p.badge, p.fantome,
         p.scores, p.essais, p.temps_ms, p.total, p.emote, p.emote_at
    from royale_rooms r
    join royale_players p on p.room_id = r.id
   where r.id = upper(btrim(p_code))
   order by p.total desc, p.joined_at asc;
$$;

grant execute on function royale_report(uuid,text,int,int,int,boolean) to anon, authenticated;
grant execute on function royale_avancer(text)                        to anon, authenticated;
-- Remplacée par royale_avancer/royale_check (v2.2) : la manche ne doit
-- plus jamais avancer sur la seule initiative d'un joueur. Conservée
-- vide pour ne pas casser un appel resté en cache côté client.
create or replace function royale_next(p_code text)
returns void language sql security definer as $$
  select royale_check(p_code);
$$;

grant execute on function royale_check(text)                          to anon, authenticated;
grant execute on function royale_next(text) to anon, authenticated;
grant execute on function royale_emote(text,uuid,text)                to anon, authenticated;
grant execute on function royale_state(text)                          to anon, authenticated;

-- =====================================================================
-- v2.3 — Fantômes plus crédibles
--
-- Leur temps était tiré indépendamment du nombre d'essais : on pouvait
-- voir « 2 essais · 1:09 », incohérent. Le temps découle désormais du
-- nombre d'essais, avec une variation, comme pour un vrai joueur.
-- =====================================================================
create or replace function royale_ghosts_manche(p_code text, p_manche int)
returns void language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); r record; v_h int; v_h2 int; v_pts int;
        v_sc int[]; v_es int[]; v_tp int[];
begin
  for r in select player_id, scores, essais, temps_ms from royale_players
            where room_id = v_code and fantome and scores[p_manche] = -1 loop
    v_h  := ('x' || substr(md5(v_code || p_manche::text || r.player_id::text), 1, 8))::bit(32)::bigint % 100;
    v_h2 := ('x' || substr(md5(r.player_id::text || p_manche::text || v_code), 1, 8))::bit(32)::bigint % 100;
    v_sc := r.scores; v_es := r.essais; v_tp := r.temps_ms;
    if v_h < 75 then
      v_es[p_manche] := 2 + (v_h % 4);                       -- 2 à 5 essais
      -- ~9 s par essai, plus une variation de 0 à 12 s : cohérent avec
      -- le nombre d'essais affiché, et toujours sous la limite de 90 s
      v_tp[p_manche] := least(88000, v_es[p_manche] * 9000 + (v_h2 % 13) * 1000);
      v_pts := greatest(10, 100 - (v_es[p_manche]-1)*15)
             + greatest(0, 30 - v_tp[p_manche]/3000);
    else
      v_es[p_manche] := 6; v_tp[p_manche] := 90000; v_pts := 0;
    end if;
    v_sc[p_manche] := v_pts;
    update royale_players
       set scores = v_sc, essais = v_es, temps_ms = v_tp,
           total  = (select sum(x) from unnest(v_sc) x where x > 0)
     where room_id = v_code and player_id = r.player_id;
  end loop;
end $$;

grant execute on function royale_ghosts_manche(text,int) to anon, authenticated;

-- =====================================================================
-- v2.3 — Pause de 10 s entre les manches
--
-- Quand le dernier joueur termine, on ne passe plus immédiatement à la
-- manche suivante : une pause commune laisse le temps de voir le
-- classement. L'échéance est stockée en base pour être IDENTIQUE chez
-- tout le monde, plutôt que recalculée par chaque appareil.
-- =====================================================================
alter table royale_rooms add column if not exists pause_jusqu timestamptz;

create or replace function royale_avancer(p_code text)
returns void language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); v_m int; v_at timestamptz;
        v_pause timestamptz; v_restants int; v_fini boolean;
begin
  select manche, manche_at, pause_jusqu into v_m, v_at, v_pause
    from royale_rooms where id = v_code and status = 'playing'
    for update;
  if v_m is null then return; end if;

  -- une pause est en cours : on attend son terme avant de basculer
  if v_pause is not null then
    if now() < v_pause then return; end if;
    perform royale_ghosts_manche(v_code, v_m);
    if v_m >= 4 then
      update royale_rooms set status = 'done', pause_jusqu = null where id = v_code and manche = v_m;
    else
      update royale_rooms set manche = v_m + 1, manche_at = now(), pause_jusqu = null
       where id = v_code and manche = v_m;
    end if;
    return;
  end if;

  select count(*) into v_restants from royale_players
   where room_id = v_code and not fantome and scores[v_m] = -1;
  v_fini := (v_restants = 0) or (v_at is not null and now() > v_at + interval '90 seconds');
  if not v_fini then return; end if;

  -- tout le monde a fini : on complète les fantômes et on ouvre la pause,
  -- pour que le classement de la manche reste lisible 10 secondes
  perform royale_ghosts_manche(v_code, v_m);
  update royale_rooms set pause_jusqu = now() + interval '10 seconds'
   where id = v_code and manche = v_m and pause_jusqu is null;
end $$;

drop function if exists royale_state(text);
create or replace function royale_state(p_code text)
returns table (
  id text, status text, is_public boolean, words text[], manche int, manche_at timestamptz,
  pause_jusqu timestamptz,
  player_id uuid, pseudo text, level int, badge text, fantome boolean,
  scores int[], essais int[], temps_ms int[], total int, emote text, emote_at timestamptz
) language sql security definer stable as $$
  select r.id, r.status, r.is_public, r.words, r.manche, r.manche_at, r.pause_jusqu,
         p.player_id, p.pseudo, p.level, p.badge, p.fantome,
         p.scores, p.essais, p.temps_ms, p.total, p.emote, p.emote_at
    from royale_rooms r
    join royale_players p on p.room_id = r.id
   where r.id = upper(btrim(p_code))
   order by p.total desc, p.joined_at asc;
$$;

grant execute on function royale_avancer(text) to anon, authenticated;
grant execute on function royale_state(text)   to anon, authenticated;

-- =====================================================================
-- v2.4 — Battle Royale : observer un joueur en cours de manche
--
-- Même principe qu'en Duel : chaque joueur publie ses tentatives au fur et
-- à mesure, et les autres peuvent les consulter. Les coups sont remis à
-- zéro à chaque manche, on ne garde que la manche en cours.
-- =====================================================================
alter table royale_players add column if not exists moves text;
alter table royale_players add column if not exists moves_manche int;

create or replace function royale_moves(p_code text, p_id uuid, p_manche int, p_moves text)
returns void language sql security definer as $$
  update royale_players
     set moves = left(coalesce(p_moves, ''), 400), moves_manche = p_manche
   where room_id = upper(btrim(p_code)) and player_id = p_id;
$$;

drop function if exists royale_state(text);
create or replace function royale_state(p_code text)
returns table (
  id text, status text, is_public boolean, words text[], manche int, manche_at timestamptz,
  pause_jusqu timestamptz,
  player_id uuid, pseudo text, level int, badge text, fantome boolean,
  scores int[], essais int[], temps_ms int[], total int, emote text, emote_at timestamptz,
  moves text, moves_manche int
) language sql security definer stable as $$
  select r.id, r.status, r.is_public, r.words, r.manche, r.manche_at, r.pause_jusqu,
         p.player_id, p.pseudo, p.level, p.badge, p.fantome,
         p.scores, p.essais, p.temps_ms, p.total, p.emote, p.emote_at,
         p.moves, p.moves_manche
    from royale_rooms r
    join royale_players p on p.room_id = r.id
   where r.id = upper(btrim(p_code))
   order by p.total desc, p.joined_at asc;
$$;

grant execute on function royale_moves(text,uuid,int,text) to anon, authenticated;
grant execute on function royale_state(text)               to anon, authenticated;

-- =====================================================================
-- v2.5 — Présence des joueurs pendant une revanche
--
-- Une revanche crée un NOUVEAU duel, où l'adversaire n'existe pas tant
-- qu'il n'a pas choisi son mot. Pendant ce temps, l'ancien duel reste le
-- seul lien entre les deux joueurs : chacun y signale où il en est
-- (résultats, choix du mot, attente) et quand il a été vu pour la
-- dernière fois — assez pour savoir s'il est parti.
-- =====================================================================
alter table duels add column if not exists p1_etat text;
alter table duels add column if not exists p1_vu   timestamptz;
alter table duels add column if not exists p2_etat text;
alter table duels add column if not exists p2_vu   timestamptz;

create or replace function duel_presence(p_code text, p_id uuid, p_etat text)
returns void language plpgsql security definer as $$
declare v_etat text := lower(btrim(coalesce(p_etat,'')));
begin
  if v_etat not in ('resultat','choix','attente','jeu') then return; end if;
  update duels set
    p1_etat = case when p1_id = p_id then v_etat else p1_etat end,
    p1_vu   = case when p1_id = p_id then now()  else p1_vu   end,
    p2_etat = case when p2_id = p_id then v_etat else p2_etat end,
    p2_vu   = case when p2_id = p_id then now()  else p2_vu   end
  where id = upper(btrim(p_code)) and (p1_id = p_id or p2_id = p_id);
end $$;

grant execute on function duel_presence(text,uuid,text) to anon, authenticated;

-- =====================================================================
-- v2.5 — Annonce Discord des parties publiques en recherche de joueurs
--
-- La base appelle elle-même le webhook Discord (extension pg_net) dès
-- qu'une partie PUBLIQUE s'ouvre. Deux garde-fous :
--   1. l'adresse du webhook vit dans une table PRIVÉE, illisible depuis le
--      jeu — le dépôt étant public, elle ne doit jamais apparaître ailleurs ;
--   2. une annonce qui échoue ne doit JAMAIS empêcher de créer une partie :
--      toute erreur est ignorée, et un délai minimum évite d'inonder le salon.
-- Tant que la ligne de configuration n'est pas remplie, rien n'est envoyé.
-- =====================================================================
create extension if not exists pg_net;

create table if not exists discord_config (
  id          int primary key default 1 check (id = 1),   -- une seule ligne
  webhook     text,
  site        text default 'https://mot-en-six.gamesbyneur.workers.dev/',
  delai_min   int  default 5,          -- minutes minimum entre deux annonces
  derniere    timestamptz
);
alter table discord_config enable row level security;
-- volontairement AUCUNE policy : ni lecture ni écriture depuis le jeu

create or replace function discord_annoncer(p_texte text)
returns void language plpgsql security definer as $$
declare c discord_config;
begin
  select * into c from discord_config where id = 1;
  if c.webhook is null or c.webhook = '' then return; end if;
  -- anti-inondation : pas plus d'une annonce toutes les N minutes
  if c.derniere is not null
     and now() < c.derniere + make_interval(mins => coalesce(c.delai_min, 5)) then return; end if;
  update discord_config set derniere = now() where id = 1;
  perform net.http_post(
    url     := c.webhook,
    body    := jsonb_build_object('content', p_texte, 'username', 'Mot en Six',
                                  'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb)),
    headers := '{"Content-Type":"application/json"}'::jsonb
  );
exception when others then
  -- quoi qu'il arrive côté Discord, la partie doit pouvoir se créer
  null;
end $$;

create or replace function discord_partie_duel()
returns trigger language plpgsql security definer as $$
declare v_site text; v_nom text := coalesce(nullif(btrim(new.p1_pseudo),''), 'Un joueur');
begin
  if not coalesce(new.is_public, false) or new.status <> 'waiting' then return new; end if;
  select coalesce(site, '') into v_site from discord_config where id = 1;
  if new.kind = 'race' then
    perform discord_annoncer('⌨️ **' || v_nom || '** lance une **Course** et cherche un adversaire !'
      || E'\nCode : **' || new.id || '** 👉 ' || v_site || '?race=' || new.id || '&src=discordlive');
  else
    perform discord_annoncer('⚔️ **' || v_nom || '** cherche un adversaire en **Duel** !'
      || E'\nCode : **' || new.id || '** 👉 ' || v_site || '?duel=' || new.id || '&src=discordlive');
  end if;
  return new;
exception when others then
  return new;               -- jamais bloquer la création d'une partie
end $$;

drop trigger if exists discord_duel_ouvert on duels;
create trigger discord_duel_ouvert after insert on duels
  for each row execute function discord_partie_duel();

create or replace function discord_partie_royale()
returns trigger language plpgsql security definer as $$
declare v_site text;
begin
  if not coalesce(new.is_public, false) or new.status <> 'waiting' then return new; end if;
  select coalesce(site, '') into v_site from discord_config where id = 1;
  perform discord_annoncer('👑 Une **Battle Royale** ouvre ses portes — 4 joueurs, 4 manches !'
    || E'\nCode : **' || new.id || '** 👉 ' || v_site || '?royale=' || new.id || '&src=discordlive');
  return new;
exception when others then
  return new;
end $$;

drop trigger if exists discord_royale_ouverte on royale_rooms;
create trigger discord_royale_ouverte after insert on royale_rooms
  for each row execute function discord_partie_royale();

-- =====================================================================
-- v2.5.3 — Adresse de diffusion : https://mot-en-six.gamesbyneur.workers.dev/
-- La valeur par défaut ne s'applique qu'aux NOUVELLES lignes : la
-- configuration déjà enregistrée garderait l'ancienne adresse sans cette
-- mise à jour. On ne touche qu'à l'ancienne valeur, pour respecter une
-- adresse que vous auriez réglée vous-même.
-- =====================================================================
alter table discord_config alter column site set default 'https://mot-en-six.gamesbyneur.workers.dev/';
update discord_config set site = 'https://mot-en-six.gamesbyneur.workers.dev/'
 where site is null or site = 'https://killianjourneau.github.io/Motus/';

-- =====================================================================
-- v2.7 — Mesure d'audience complète (toujours anonyme)
--
-- De nouveaux compteurs, toujours des compteurs PAR JOUR et jamais un
-- identifiant : rétention (revenu à J1, J7, J30), entonnoir des débuts,
-- durée des sessions, heure de visite, appareil, système, navigateur,
-- boutique du chat, préférences, erreurs, et adresse du site utilisée
-- (dom:github = ancienne adresse GitHub Pages, dom:workers = la nouvelle).
-- La liste blanche reste stricte : un préfixe connu, puis 1 à 12
-- caractères a-z / 0-9. Impossible d'y glisser un pseudo ou du texte.
-- =====================================================================
create or replace function stats_ping(p_cle text)
returns void language plpgsql security definer as $$
declare v_cle text;
begin
  v_cle := lower(btrim(coalesce(p_cle, '')));
  if v_cle !~ '^(visite|nouveau|fidele|installe|habitue|debutant|session|(partie|gagne|mode|ret|fun|duree|heure|app|os|nav|bq|pref|err|dom):[a-z0-9]{1,12})$'
    then return; end if;

  insert into stats_daily (jour, cle, valeur)
  values (current_date, v_cle, 1)
  on conflict (jour, cle) do update set valeur = stats_daily.valeur + 1;
end $$;

grant execute on function stats_ping(text) to anon, authenticated;

-- =====================================================================
-- v2.8 — Défense : un mot percé reste en jeu
--
-- Avant : dès qu'un joueur perçait une défense, elle passait « tombée »
-- et PLUS PERSONNE ne pouvait l'attaquer jusqu'à ce que son propriétaire
-- change de mot. Désormais, tant que le mot n'a pas changé, CHAQUE joueur
-- peut l'attaquer une fois ; le mot cumule ses « repoussées » et ses
-- « percées » (cur_wins / cur_losses), et le défenseur décide s'il en change.
--
-- Aussi :
--  - une attaque commencée puis abandonnée (appli fermée) restait « en
--    cours » pour toujours et ne comptait nulle part : après 24 h, elle est
--    comptée comme repoussée (defense_expirer) ;
--  - chaque attaque retient le mot visé et le pseudo du défenseur, pour un
--    historique complet tenu par le serveur (sur tous les appareils) :
--    defense_feed (attaques subies, par mot) et defense_history (mes attaques) ;
--  - defense_report renvoie le bilan du mot (« tu es le 3e à le percer »).
-- Sans risque à rejouer.
-- =====================================================================
alter table defense_attacks add column if not exists word text;              -- mot visé (obfusqué, comme dans defenses)
alter table defense_attacks add column if not exists defender_pseudo text;
create index if not exists defense_attacks_encours_idx on defense_attacks (created_at) where not done;
create index if not exists defense_attacks_attaquant_idx on defense_attacks (attacker_id, created_at desc);

-- les défenses « tombées » redeviennent attaquables (la colonne reste, inutilisée)
update defenses set broken = false where broken;

-- ---------- Attaques abandonnées depuis plus de 24 h : repoussées ----------
create or replace function defense_expirer()
returns void language plpgsql security definer as $$
declare r record;
begin
  for r in
    update defense_attacks set done = true, won = false, tries = 0
     where not done and created_at < now() - interval '24 hours'
    returning defender_id, version
  loop
    update defenses
       set wins = wins + 1,
           cur_wins = cur_wins + (case when version = r.version then 1 else 0 end)
     where player_id = r.defender_id;
  end loop;
end $$;

-- ---------- Ma défense (et ménage des attaques abandonnées) ----------
create or replace function defense_mine(p_id uuid)
returns defenses language plpgsql security definer as $$
declare v_row defenses;
begin
  perform defense_expirer();
  select * into v_row from defenses where player_id = p_id;
  return v_row;
end $$;

-- ---------- Cibles : un mot percé reste attaquable ----------
create or replace function defense_targets(p_id uuid, p_limit int default 20)
returns table (
  player_id uuid, pseudo text, level int, badge text,
  wlen int, version int, wins int, losses int,
  taunt int, rate_sum int, rate_count int, cur_wins int, cur_losses int
) language sql security definer stable as $$
  select d.player_id, d.pseudo, d.level, d.badge, d.wlen, d.version, d.wins, d.losses,
         d.taunt, d.rate_sum, d.rate_count, d.cur_wins, d.cur_losses
    from defenses d
   where d.player_id <> p_id
     and not exists (
       select 1 from defense_attacks a
        where a.defender_id = d.player_id
          and a.attacker_id = p_id
          and a.version = d.version
     )
   order by d.updated_at desc
   limit greatest(1, least(coalesce(p_limit, 20), 50));
$$;

-- ---------- Lancer une attaque : plus de blocage après une percée ----------
create or replace function defense_attack(p_id uuid, p_pseudo text, p_target uuid)
returns table (word text, wlen int, version int, pseudo text) language plpgsql security definer as $$
declare d defenses;
begin
  if p_id = p_target then raise exception 'soi-meme'; end if;
  select * into d from defenses where player_id = p_target for update;
  if d.player_id is null then raise exception 'introuvable'; end if;

  begin
    insert into defense_attacks (defender_id, attacker_id, attacker_pseudo, version, word, defender_pseudo)
    values (p_target, p_id, p_pseudo, d.version, d.word, d.pseudo);
  exception when unique_violation then
    raise exception 'deja-tente';
  end;

  return query select d.word, d.wlen, d.version, d.pseudo;
end $$;

-- ---------- Résultat : le mot reste en jeu ; on renvoie son bilan ----------
drop function if exists defense_report(uuid,uuid,int,int,boolean);
create or replace function defense_report(
  p_id uuid, p_target uuid, p_version int, p_tries int, p_won boolean
) returns table (cur_wins int, cur_losses int, deja boolean)
language plpgsql security definer as $$
declare v_done boolean; v_deja boolean := false;
begin
  select a.done into v_done from defense_attacks a
   where a.defender_id = p_target and a.attacker_id = p_id and a.version = p_version;
  if v_done is null then raise exception 'introuvable'; end if;

  if v_done then
    v_deja := true;                                  -- déjà comptabilisé : on renvoie juste le bilan
  else
    update defense_attacks a
       set tries = greatest(0, least(coalesce(p_tries,0), 6)), won = coalesce(p_won,false), done = true
     where a.defender_id = p_target and a.attacker_id = p_id and a.version = p_version;
    if p_won then
      update defenses d set losses = d.losses + 1,
                            cur_losses = d.cur_losses + (case when d.version = p_version then 1 else 0 end),
                            updated_at = now()
       where d.player_id = p_target;
    else
      update defenses d set wins = d.wins + 1,
                            cur_wins = d.cur_wins + (case when d.version = p_version then 1 else 0 end)
       where d.player_id = p_target;
    end if;
  end if;

  return query select d.cur_wins, d.cur_losses, v_deja
                 from defenses d where d.player_id = p_target and d.version = p_version;
end $$;

-- ---------- Attaques subies, avec le mot visé ----------
drop function if exists defense_feed(uuid, int);
create or replace function defense_feed(p_id uuid, p_limit int default 15)
returns table (
  attacker_pseudo text, tries int, won boolean, seen boolean, stars int, created_at timestamptz,
  version int, word text, actuel boolean
) language plpgsql security definer as $$
begin
  perform defense_expirer();
  return query
  select a.attacker_pseudo, a.tries, a.won, a.seen, a.stars, a.created_at,
         a.version, a.word, (a.version = d.version)
    from defense_attacks a
    left join defenses d on d.player_id = a.defender_id
   where a.defender_id = p_id and a.done
   order by a.created_at desc
   limit greatest(1, least(coalesce(p_limit, 15), 100));
end $$;

-- ---------- Mes attaques (tenues par le serveur : tous mes appareils) ----------
create or replace function defense_history(p_id uuid, p_limit int default 40)
returns table (
  defender_id uuid, pseudo text, tries int, won boolean, created_at timestamptz,
  word text, actuel boolean
) language sql security definer stable as $$
  select a.defender_id, coalesce(d.pseudo, a.defender_pseudo, 'Anonyme'), a.tries, a.won, a.created_at,
         a.word, (d.version is not distinct from a.version)
    from defense_attacks a
    left join defenses d on d.player_id = a.defender_id
   where a.attacker_id = p_id and a.done
   order by a.created_at desc
   limit greatest(1, least(coalesce(p_limit, 40), 100));
$$;

grant execute on function defense_expirer()                          to anon, authenticated;
grant execute on function defense_mine(uuid)                         to anon, authenticated;
grant execute on function defense_targets(uuid,int)                  to anon, authenticated;
grant execute on function defense_attack(uuid,text,uuid)             to anon, authenticated;
grant execute on function defense_report(uuid,uuid,int,int,boolean)  to anon, authenticated;
grant execute on function defense_feed(uuid,int)                     to anon, authenticated;
grant execute on function defense_history(uuid,int)                  to anon, authenticated;

-- =====================================================================
-- v2.8.1 — Défense : la première lettre avant d'attaquer, et le lien
-- « viens attaquer ma défense » qui mène droit au bon joueur
--
-- Le jeu donne de toute façon la première lettre en début de partie : la
-- montrer dans la liste évite de « gâcher » sa seule tentative sur un mot
-- dont on découvre trop tard qu'il commence par X et fait 12 lettres.
-- p_pseudo (facultatif) filtre sur un joueur : utilisé par le lien partagé.
-- =====================================================================
create or replace function defense_premiere(p_word text)
returns text language plpgsql immutable as $$
begin
  -- les mots sont stockés retournés puis encodés en base64 (voir hide() dans duel.js)
  return left(reverse(convert_from(decode(p_word, 'base64'), 'UTF8')), 1);
exception when others then
  return null;
end $$;

drop function if exists defense_targets(uuid,int);
drop function if exists defense_targets(uuid,int,text);
create or replace function defense_targets(p_id uuid, p_limit int default 20, p_pseudo text default null)
returns table (
  player_id uuid, pseudo text, level int, badge text,
  wlen int, version int, wins int, losses int,
  taunt int, rate_sum int, rate_count int, cur_wins int, cur_losses int,
  premiere text
) language sql security definer stable as $$
  select d.player_id, d.pseudo, d.level, d.badge, d.wlen, d.version, d.wins, d.losses,
         d.taunt, d.rate_sum, d.rate_count, d.cur_wins, d.cur_losses,
         defense_premiere(d.word)
    from defenses d
   where d.player_id <> p_id
     and (p_pseudo is null or lower(d.pseudo) = lower(btrim(p_pseudo)))
     and not exists (
       select 1 from defense_attacks a
        where a.defender_id = d.player_id
          and a.attacker_id = p_id
          and a.version = d.version
     )
   order by d.updated_at desc
   limit greatest(1, least(coalesce(p_limit, 20), 50));
$$;

grant execute on function defense_targets(uuid,int,text) to anon, authenticated;

-- =====================================================================
-- v2.9 — Battle Royale : les émotes de Noël (calendrier de l'avent)
-- « noel » (🎅 Joyeux Noël !) et « bonhomme » (⛄) rejoignent la liste
-- blanche. Le jeu ne les propose qu'aux joueurs qui les ont débloquées,
-- mais tout le monde les voit s'afficher.
-- =====================================================================
create or replace function royale_emote(p_code text, p_id uuid, p_emote text)
returns void language plpgsql security definer as $$
begin
  if p_emote !~ '^(gg|bravo|vite|oups|lol|coeur|feu|deception|noel|bonhomme)$' then return; end if;
  update royale_players set emote = p_emote, emote_at = now()
   where room_id = upper(btrim(p_code)) and player_id = p_id;
end $$;
grant execute on function royale_emote(text,uuid,text) to anon, authenticated;

-- =====================================================================
-- v2.10 — Traîneau (Noël) : records de la saison
--
-- Un record par joueur et par saison (« 2026 » pour Noël 2026) : seul le
-- meilleur score est gardé. Comptent la course du jour et les tentatives
-- bonus gagnées dans le calendrier de l'avent ; l'entraînement, jamais.
-- Le score est borné : un envoi fantaisiste ne peut pas écraser le classement.
-- =====================================================================
create table if not exists traineau_records (
  player_id uuid not null,
  saison    text not null,
  pseudo    text,
  score     int  not null,
  distance  int  default 0,
  at        timestamptz default now(),
  primary key (player_id, saison)
);
alter table traineau_records enable row level security;
drop policy if exists "lecture traineau" on traineau_records;
create policy "lecture traineau" on traineau_records for select using (true);

create or replace function traineau_record(
  p_id uuid, p_pseudo text, p_score int, p_distance int, p_saison text
) returns void language plpgsql security definer as $$
begin
  if p_score is null or p_score < 0 or p_score > 200000 then return; end if;
  if coalesce(p_saison, '') !~ '^[0-9]{4}$' then return; end if;
  insert into traineau_records (player_id, saison, pseudo, score, distance, at)
  values (p_id, p_saison, left(coalesce(p_pseudo, 'Anonyme'), 24), p_score, greatest(0, coalesce(p_distance, 0)), now())
  on conflict (player_id, saison) do update
    set pseudo   = excluded.pseudo,
        distance = case when excluded.score > traineau_records.score then excluded.distance else traineau_records.distance end,
        at       = case when excluded.score > traineau_records.score then now() else traineau_records.at end,
        score    = greatest(traineau_records.score, excluded.score);
end $$;

drop function if exists traineau_top(text, int);
create or replace function traineau_top(p_saison text, p_limit int default 20)
returns table (pseudo text, score int, distance int, at timestamptz)
language sql security definer stable as $$
  select t.pseudo, t.score, t.distance, t.at
    from traineau_records t
   where t.saison = p_saison
   order by t.score desc, t.at asc
   limit greatest(1, least(coalesce(p_limit, 20), 50));
$$;

grant execute on function traineau_record(uuid,text,int,int,text) to anon, authenticated;
grant execute on function traineau_top(text,int)                  to anon, authenticated;

-- =====================================================================
-- v2.11 — Battle Royale : lancement à l'unanimité, émotes du Duel, bilan
--
-- 1. Lancer la partie : avec moins de 4 joueurs, TOUS les joueurs présents
--    doivent se déclarer prêts ; à 4, le premier « prêt » lance. Un joueur
--    qui n'a plus donné signe de vie depuis 1 min ne bloque pas le vote, et
--    il est retiré de la salle au lancement (sa place va à un fantôme).
--    royale_start (anciennes versions du jeu) applique la même règle :
--    plus personne ne peut lancer seul une partie à plusieurs.
-- 2. Émotes : les mêmes que le Duel (bonjour, bienjoue, incroyable,
--    traque, oups, essai, noel, bonhomme). Les anciennes restent acceptées
--    le temps que tout le monde ait la nouvelle version.
-- 3. royale_bilan : les parties réellement terminées d'un joueur, avec son
--    rang. Sert à recompter les badges, gonflés par un bug d'affichage
--    (le classement final comptait une partie à chaque rafraîchissement).
-- =====================================================================
alter table royale_players add column if not exists pret  boolean default false;
alter table royale_players add column if not exists vu_at timestamptz default now();

create or replace function royale_inscrire(
  p_room text, p_id uuid, p_pseudo text, p_level int, p_badge text
) returns void language sql security definer as $$
  insert into royale_players (room_id, player_id, pseudo, level, badge, vu_at)
  values (p_room, p_id, left(coalesce(p_pseudo,'Anonyme'),24), coalesce(p_level,1), p_badge, now())
  on conflict (room_id, player_id) do update
    set pseudo = excluded.pseudo, level = excluded.level, badge = excluded.badge, vu_at = now();
$$;

-- Lancement effectif (interne) : retire les absents, comble par des fantômes.
create or replace function royale_demarrer(p_code text)
returns void language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); v_nb int; i int;
        v_noms text[] := array['Ombre','Écho','Mirage','Spectre'];
begin
  perform 1 from royale_rooms where id = v_code and status = 'waiting' for update;
  if not found then return; end if;
  delete from royale_players
   where room_id = v_code and not fantome and vu_at < now() - interval '60 seconds';
  select count(*) into v_nb from royale_players where room_id = v_code;
  i := 0;
  while v_nb < 4 loop
    i := i + 1;
    insert into royale_players (room_id, player_id, pseudo, level, badge, fantome)
    values (v_code, md5(v_code || ':fantome:' || i)::uuid, v_noms[i] || ' 🤖', 1 + (i * 2), '🤖', true)
    on conflict do nothing;
    v_nb := v_nb + 1;
  end loop;
  update royale_rooms
     set status = 'playing', manche = 1, started_at = now(), manche_at = now()
   where id = v_code;
end $$;
revoke execute on function royale_demarrer(text) from public, anon, authenticated;

-- La règle de lancement : moins de 4 présents → tous prêts ; 4 → un seul suffit.
create or replace function royale_peut_lancer(p_code text)
returns boolean language sql security definer stable as $$
  select count(*) > 0
     and (case when count(*) >= 4 then bool_or(coalesce(pret, false))
               else bool_and(coalesce(pret, false)) end)
    from royale_players
   where room_id = upper(btrim(p_code)) and not fantome
     and vu_at >= now() - interval '60 seconds';
$$;
revoke execute on function royale_peut_lancer(text) from public, anon, authenticated;

-- Ancien bouton « Lancer » : ne passe plus en force.
create or replace function royale_start(p_code text)
returns void language plpgsql security definer as $$
begin
  if royale_peut_lancer(p_code) then perform royale_demarrer(p_code); end if;
end $$;
grant execute on function royale_start(text) to anon, authenticated;

-- Salle d'attente : signe de vie (p_pret null) ou changement d'avis.
-- Rend 'lance' si la partie démarre, 'absent' si le joueur n'est plus inscrit.
create or replace function royale_lobby(p_code text, p_id uuid, p_pret boolean)
returns text language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code));
begin
  if not exists (select 1 from royale_rooms where id = v_code and status = 'waiting') then return 'ferme'; end if;
  update royale_players set vu_at = now(), pret = coalesce(p_pret, pret)
   where room_id = v_code and player_id = p_id and not fantome;
  if not found then return 'absent'; end if;
  if royale_peut_lancer(v_code) then perform royale_demarrer(v_code); return 'lance'; end if;
  return 'ok';
end $$;
grant execute on function royale_lobby(text,uuid,boolean) to anon, authenticated;

-- Quitter la salle d'attente libère la place.
create or replace function royale_quitter(p_code text, p_id uuid)
returns void language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code));
begin
  delete from royale_players p using royale_rooms r
   where r.id = v_code and r.status = 'waiting' and p.room_id = r.id and p.player_id = p_id and not p.fantome;
  if royale_peut_lancer(v_code) then perform royale_demarrer(v_code); end if;
end $$;
grant execute on function royale_quitter(text,uuid) to anon, authenticated;

create or replace function royale_emote(p_code text, p_id uuid, p_emote text)
returns void language plpgsql security definer as $$
begin
  if p_emote !~ '^(bonjour|bienjoue|incroyable|traque|oups|essai|noel|bonhomme|gg|bravo|vite|lol|coeur|feu|deception)$' then return; end if;
  update royale_players set emote = p_emote, emote_at = now()
   where room_id = upper(btrim(p_code)) and player_id = p_id;
end $$;
grant execute on function royale_emote(text,uuid,text) to anon, authenticated;

create or replace function masque(p uuid) returns uuid
language sql immutable strict as $$ select md5('mes-public:' || p::text)::uuid $$;

drop function if exists royale_state(text);
create or replace function royale_state(p_code text)
returns table (
  id text, status text, is_public boolean, words text[], manche int, manche_at timestamptz,
  pause_jusqu timestamptz,
  player_id uuid, pseudo text, level int, badge text, fantome boolean,
  scores int[], essais int[], temps_ms int[], total int, emote text, emote_at timestamptz,
  moves text, moves_manche int, pret boolean, present boolean, maintenant timestamptz
) language sql security definer stable as $$
  select r.id, r.status, r.is_public, r.words, r.manche, r.manche_at, r.pause_jusqu,
         masque(p.player_id), p.pseudo, p.level, p.badge, p.fantome,
         p.scores, p.essais, p.temps_ms, p.total, p.emote, p.emote_at,
         p.moves, p.moves_manche, coalesce(p.pret, false),
         p.fantome or p.vu_at >= now() - interval '60 seconds', now()
    from royale_rooms r
    join royale_players p on p.room_id = r.id
   where r.id = upper(btrim(p_code))
   order by p.total desc, p.joined_at asc;
$$;
grant execute on function royale_state(text) to anon, authenticated;

-- Les parties terminées d'un joueur et son rang (fantômes compris, comme
-- à l'écran de fin). Même ordre que le classement : total, puis arrivée.
create or replace function royale_bilan(p_id uuid)
returns table (code text, rang int, total int)
language sql security definer stable as $$
  select x.room_id, x.rang::int, x.total from (
    select p.room_id, p.player_id, p.total,
           row_number() over (partition by p.room_id order by p.total desc, p.joined_at asc) as rang
      from royale_players p
      join royale_rooms r on r.id = p.room_id and r.status = 'done'
     where p.room_id in (select q.room_id from royale_players q where q.player_id = p_id)
  ) x
   where x.player_id = p_id
   order by x.room_id
   limit 5000;
$$;
grant execute on function royale_bilan(uuid) to anon, authenticated;

-- =====================================================================
-- v2.12 — SÉCURITÉ DES COMPTES
--
-- L'identifiant d'un profil (uuid) est aussi son CODE DE RÉCUPÉRATION :
-- qui le connaît peut ouvrir le compte. Or il sortait de la base à
-- plusieurs endroits : classements (select=id), Duel et Course (p1_id /
-- p2_id de l'adversaire), Défense (player_id des cibles), Battle Royale
-- (player_id de tous les joueurs de la salle), et les tables lisibles par
-- tous (royale_players, race_records, memo_records, traineau_records).
--
-- Règle désormais : l'identifiant d'un AUTRE joueur ne sort jamais. À sa
-- place, son « masque » : md5('mes-public:' || id), mis au format uuid.
-- Il est stable (le jeu peut reconnaître un joueur d'une partie à l'autre)
-- mais ne permet pas de remonter au code. Chaque joueur calcule son propre
-- masque (profiles/profile.js, Profile.pub) pour se reconnaître.
--
-- Profils et résultats du jour : plus aucune écriture directe, plus de
-- lecture de l'identifiant ni des données privées (data) ; tout passe par
-- des fonctions qui demandent son propre code.
--
-- Enfin, compte_nouveau_code : un joueur peut changer son code (l'ancien
-- est alors refusé partout), pour les comptes dont le code a déjà pu fuiter.
-- =====================================================================
create or replace function masque(p uuid) returns uuid
language sql immutable strict as $$ select md5('mes-public:' || p::text)::uuid $$;

-- ---------- Profils ----------
alter table profiles add column if not exists pub uuid generated always as (masque(id)) stored;
create index if not exists profiles_pub_idx on profiles (pub);

create table if not exists comptes_retires (id uuid primary key, at timestamptz default now());
alter table comptes_retires enable row level security;
revoke all on comptes_retires from anon, authenticated;

-- Lecture publique : uniquement ce qu'affichent les classements.
revoke all on profiles from anon, authenticated;
grant select (pub, pseudo, level, xp, games, wins, badge, elo, elo_games, updated_at)
  on profiles to anon, authenticated;

drop function if exists profil_lire(uuid);
create or replace function profil_lire(p_id uuid)
returns setof profiles language plpgsql security definer stable as $$
begin
  if exists (select 1 from comptes_retires where id = p_id) then raise exception 'code-change'; end if;
  return query select * from profiles where id = p_id;
end $$;

create or replace function profil_ecrire(
  p_id uuid, p_pseudo text, p_xp int, p_games int, p_wins int, p_level int,
  p_badge text, p_data jsonb, p_updated_at timestamptz
) returns void language plpgsql security definer as $$
begin
  if p_id is null then return; end if;
  if exists (select 1 from comptes_retires where id = p_id) then raise exception 'code-change'; end if;
  insert into profiles (id, pseudo, xp, games, wins, level, badge, data, updated_at)
  values (p_id, left(p_pseudo, 24), greatest(0, coalesce(p_xp, 0)), greatest(0, coalesce(p_games, 0)),
          greatest(0, coalesce(p_wins, 0)), greatest(1, coalesce(p_level, 1)), left(p_badge, 16),
          p_data, coalesce(p_updated_at, now()))
  on conflict (id) do update
    set pseudo = excluded.pseudo, xp = excluded.xp, games = excluded.games, wins = excluded.wins,
        level = excluded.level, badge = excluded.badge, data = excluded.data, updated_at = excluded.updated_at;
end $$;

-- ---------- Résultats du jour ----------
-- (écrits en SQL dynamique : la table a été créée à la main au début du
-- projet, ses types exacts — texte ou date, texte ou uuid — ne sont pas
-- garantis ; les littéraux s'adaptent à la colonne)
revoke all on daily_results from anon, authenticated;
grant select (pseudo, game, day, tries, won, created_at) on daily_results to anon, authenticated;

create or replace function jour_ecrire(
  p_id uuid, p_pseudo text, p_game text, p_day text, p_tries int, p_won boolean
) returns boolean language plpgsql security definer as $$
begin
  if p_id is null or coalesce(p_game, '') !~ '^[a-z]{2,16}$' or coalesce(p_day, '') !~ '^\d{4}-\d{2}-\d{2}$' then return false; end if;
  if exists (select 1 from comptes_retires where id = p_id) then raise exception 'code-change'; end if;
  -- le PREMIER résultat du jour fait foi (comme avant : ignore-duplicates)
  execute format('insert into daily_results (player_id, pseudo, game, day, tries, won) values (%L, %L, %L, %L, %L, %L)
                  on conflict (player_id, game, day) do nothing',
                 p_id, left(coalesce(p_pseudo, ''), 24), p_game, p_day,
                 p_tries, coalesce(p_won, false));
  return true;
end $$;

create or replace function jour_mes_resultats(p_id uuid, p_game text, p_day text default null, p_limit int default 400)
returns table (day text, tries int, won boolean) language plpgsql security definer stable as $$
begin
  return query execute format(
    'select day::text, tries::int, won from daily_results
      where player_id::text = %L and game = %L %s order by day desc limit %s',
    p_id::text, p_game, case when p_day is null then '' else format('and day::text = %L', p_day) end,
    greatest(1, least(coalesce(p_limit, 400), 400)));
end $$;

-- ---------- Administration (modérateurs seulement) ----------
create or replace function admin_joueurs(p_admin uuid, p_q text default null)
returns table (pub uuid, pseudo text, level int, games int, wins int, badge text, updated_at timestamptz)
language plpgsql security definer stable as $$
begin
  if not is_admin(p_admin) then return; end if;
  return query
  select p.pub, p.pseudo::text, p.level::int, p.games::int, p.wins::int, p.badge::text, p.updated_at
    from profiles p
   where p_q is null or p_q = '' or p.pseudo ilike '%' || replace(replace(p_q, '%', ''), '_', '') || '%'
   order by p.updated_at desc nulls last
   limit case when coalesce(p_q, '') = '' then 25 else 30 end;
end $$;

create or replace function admin_fiche(p_admin uuid, p_pub uuid)
returns table (pseudo text, xp int, games int, wins int, level int, badge text, data jsonb,
               updated_at timestamptz, elo int, elo_games int)
language plpgsql security definer stable as $$
begin
  if not is_admin(p_admin) then return; end if;
  return query select p.pseudo::text, p.xp::int, p.games::int, p.wins::int, p.level::int, p.badge::text,
                      p.data, p.updated_at, p.elo::int, p.elo_games::int
                 from profiles p where p.pub = p_pub;
end $$;

create or replace function admin_jours(p_admin uuid, p_pub uuid, p_depuis text)
returns table (game text, day text, tries int, won boolean)
language plpgsql security definer stable as $$
declare v_id uuid;
begin
  if not is_admin(p_admin) then return; end if;
  select id into v_id from profiles where pub = p_pub;
  if v_id is null then return; end if;
  return query execute format(
    'select game::text, day::text, tries::int, won from daily_results
      where player_id::text = %L and day::text >= %L order by day desc limit 600', v_id::text, p_depuis);
end $$;

-- ---------- Tables de records : plus de player_id lisible ----------
revoke all on race_records from anon, authenticated;
grant select (theme, pseudo, ms, words, at) on race_records to anon, authenticated;
revoke all on memo_records, traineau_records, royale_rooms, royale_players from anon, authenticated;
drop policy if exists "lecture memo"      on memo_records;
drop policy if exists "lecture traineau"  on traineau_records;
drop policy if exists "lecture salles"    on royale_rooms;
drop policy if exists "lecture joueurs"   on royale_players;
revoke all on duels, defenses, defense_attacks, app_admins, perso_suggestions from anon, authenticated;

-- ---------- Duel et Course : l'adversaire masqué ----------
create or replace function duel_masque(d duels) returns duels language plpgsql immutable as $$
begin
  d.p1_id := masque(d.p1_id); d.p2_id := masque(d.p2_id);
  return d;
end $$;

create or replace function duel_create(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_word text
) returns duels language plpgsql security definer as $$
declare v_code text; v_row duels; v_n int := 0;
begin
  perform duel_gc();
  loop
    v_n := v_n + 1;
    v_code := '';
    for i in 1..5 loop
      v_code := v_code || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1);
    end loop;
    begin
      insert into duels (id, status, p1_id, p1_pseudo, p1_level, p1_badge, word1, p1_elo)
      values (v_code, 'waiting', p_id, p_pseudo, p_level, p_badge, p_word,
              coalesce((select elo from profiles where id = p_id), 1000))
      returning * into v_row;
      return duel_masque(v_row);
    exception when unique_violation then
      if v_n > 12 then raise exception 'code-indisponible'; end if;
    end;
  end loop;
end $$;

create or replace function duel_join(
  p_code text, p_id uuid, p_pseudo text, p_level int, p_badge text, p_word text
) returns duels language plpgsql security definer as $$
declare v_row duels; v_code text := upper(trim(p_code));
begin
  update duels set
    p2_id = p_id, p2_pseudo = p_pseudo, p2_level = p_level, p2_badge = p_badge,
    word2 = p_word, status = 'playing',
    p2_elo = coalesce((select elo from profiles where id = p_id), 1000),
    started_at = coalesce(started_at, now())
  where id = v_code and p1_id <> p_id and (p2_id is null or p2_id = p_id)
    and created_at > now() - interval '2 hours'
  returning * into v_row;
  if v_row.id is null then
    if not exists (select 1 from duels where id = v_code) then raise exception 'introuvable';
    elsif exists (select 1 from duels where id = v_code and p1_id = p_id) then raise exception 'soi-meme';
    elsif exists (select 1 from duels where id = v_code and created_at <= now() - interval '2 hours') then raise exception 'expiree';
    else raise exception 'complet';
    end if;
  end if;
  return duel_masque(v_row);
end $$;

create or replace function duel_get(p_code text)
returns duels language plpgsql security definer stable as $$
declare v_row duels;
begin
  select * into v_row from duels where id = upper(trim(p_code));
  if v_row.id is null then return null; end if;
  return duel_masque(v_row);
end $$;

create or replace function duel_report(
  p_code text, p_id uuid, p_tries int, p_ms int, p_won boolean
) returns duels language plpgsql security definer as $$
declare v_row duels; v_code text := upper(trim(p_code));
begin
  update duels set
    p1_tries = case when p1_id = p_id then p_tries else p1_tries end,
    p1_ms    = case when p1_id = p_id then p_ms    else p1_ms    end,
    p1_won   = case when p1_id = p_id then p_won   else p1_won   end,
    p1_done  = case when p1_id = p_id then true    else p1_done  end,
    p2_tries = case when p2_id = p_id then p_tries else p2_tries end,
    p2_ms    = case when p2_id = p_id then p_ms    else p2_ms    end,
    p2_won   = case when p2_id = p_id then p_won   else p2_won   end,
    p2_done  = case when p2_id = p_id then true    else p2_done  end
  where id = v_code and (p1_id = p_id or p2_id = p_id)
  returning * into v_row;
  if v_row.id is null then raise exception 'introuvable'; end if;
  if coalesce(v_row.kind,'duel') = 'race' and p_won then
    perform race_record_check(v_code, p_id);
  end if;
  if coalesce(v_row.p1_done,false) and coalesce(v_row.p2_done,false) then
    update duels set status = 'done' where id = v_code returning * into v_row;
    perform duel_apply_elo(v_code);
    select * into v_row from duels where id = v_code;
  end if;
  return duel_masque(v_row);
end $$;

create or replace function duel_emote(p_code text, p_id uuid, p_emote text)
returns duels language plpgsql security definer as $$
declare v_row duels; v_code text := upper(trim(p_code));
begin
  update duels set
    p1_emote = case when p1_id = p_id then p_emote else p1_emote end,
    p2_emote = case when p2_id = p_id then p_emote else p2_emote end
  where id = v_code and (p1_id = p_id or p2_id = p_id)
  returning * into v_row;
  if v_row.id is null then raise exception 'introuvable'; end if;
  return duel_masque(v_row);
end $$;

create or replace function duel_moves(p_code text, p_id uuid, p_moves text)
returns duels language plpgsql security definer as $$
declare v_row duels; v_code text := upper(trim(p_code));
begin
  update duels set
    p1_moves = case when p1_id = p_id then p_moves else p1_moves end,
    p2_moves = case when p2_id = p_id then p_moves else p2_moves end
  where id = v_code and (p1_id = p_id or p2_id = p_id)
  returning * into v_row;
  if v_row.id is null then raise exception 'introuvable'; end if;
  return duel_masque(v_row);
end $$;

create or replace function race_create(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_words text, p_theme text
) returns duels language plpgsql security definer as $$
declare v_code text; v_row duels; v_n int := 0;
begin
  perform duel_gc();
  loop
    v_n := v_n + 1;
    v_code := '';
    for i in 1..5 loop
      v_code := v_code || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1);
    end loop;
    begin
      insert into duels (id, status, kind, p1_id, p1_pseudo, p1_level, p1_badge, words, race_theme)
      values (v_code, 'waiting', 'race', p_id, p_pseudo, p_level, p_badge, p_words, p_theme)
      returning * into v_row;
      return duel_masque(v_row);
    exception when unique_violation then
      if v_n > 12 then raise exception 'code-indisponible'; end if;
    end;
  end loop;
end $$;

create or replace function race_join(
  p_code text, p_id uuid, p_pseudo text, p_level int, p_badge text
) returns duels language plpgsql security definer as $$
declare v_row duels; v_code text := upper(trim(p_code));
begin
  update duels set
    p2_id = p_id, p2_pseudo = p_pseudo, p2_level = p_level, p2_badge = p_badge,
    status = 'playing', started_at = coalesce(started_at, now())
  where id = v_code and kind = 'race' and p1_id <> p_id and (p2_id is null or p2_id = p_id)
    and created_at > now() - interval '2 hours'
  returning * into v_row;
  if v_row.id is null then
    if not exists (select 1 from duels where id = v_code) then raise exception 'introuvable';
    elsif exists (select 1 from duels where id = v_code and kind <> 'race') then raise exception 'mauvais-type';
    elsif exists (select 1 from duels where id = v_code and p1_id = p_id) then raise exception 'soi-meme';
    elsif exists (select 1 from duels where id = v_code and created_at <= now() - interval '2 hours') then raise exception 'expiree';
    else raise exception 'complet';
    end if;
  end if;
  return duel_masque(v_row);
end $$;

create or replace function duel_quick(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_word text
) returns duels language plpgsql security definer as $$
declare v_row duels; v_code text; v_n int := 0; v_target text;
begin
  perform duel_gc();
  select id into v_target from duels
   where kind = 'duel' and coalesce(is_public, false) and status = 'waiting'
     and p1_id <> p_id and p2_id is null and created_at > now() - interval '30 minutes'
   order by created_at limit 1 for update skip locked;
  if v_target is not null then
    return duel_join(v_target, p_id, p_pseudo, p_level, p_badge, p_word);   -- déjà masqué
  end if;
  loop
    v_n := v_n + 1;
    v_code := '';
    for i in 1..5 loop
      v_code := v_code || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1);
    end loop;
    begin
      insert into duels (id, status, kind, is_public, p1_id, p1_pseudo, p1_level, p1_badge, word1)
      values (v_code, 'waiting', 'duel', true, p_id, p_pseudo, p_level, p_badge, p_word)
      returning * into v_row;
      return duel_masque(v_row);
    exception when unique_violation then
      if v_n > 12 then raise exception 'code-indisponible'; end if;
    end;
  end loop;
end $$;

create or replace function race_quick(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_words text, p_theme text
) returns duels language plpgsql security definer as $$
declare v_row duels; v_code text; v_n int := 0; v_target text;
begin
  perform duel_gc();
  select id into v_target from duels
   where kind = 'race' and coalesce(is_public, false) and status = 'waiting'
     and p1_id <> p_id and p2_id is null and created_at > now() - interval '30 minutes'
   order by created_at limit 1 for update skip locked;
  if v_target is not null then
    return race_join(v_target, p_id, p_pseudo, p_level, p_badge);            -- déjà masqué
  end if;
  loop
    v_n := v_n + 1;
    v_code := '';
    for i in 1..5 loop
      v_code := v_code || substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1);
    end loop;
    begin
      insert into duels (id, status, kind, is_public, p1_id, p1_pseudo, p1_level, p1_badge, words, race_theme)
      values (v_code, 'waiting', 'race', true, p_id, p_pseudo, p_level, p_badge, p_words, p_theme)
      returning * into v_row;
      return duel_masque(v_row);
    exception when unique_violation then
      if v_n > 12 then raise exception 'code-indisponible'; end if;
    end;
  end loop;
end $$;
-- duel_rematch / race_rematch et les anciennes signatures appellent les
-- fonctions ci-dessus : leur résultat est donc déjà masqué.

-- ---------- Défense : les cibles masquées ----------
create or replace function defense_cible(p_target uuid) returns uuid
language sql security definer stable as $$
  select player_id from defenses where masque(player_id) = p_target limit 1;
$$;
revoke execute on function defense_cible(uuid) from public, anon, authenticated;

drop function if exists defense_targets(uuid,int,text);
create or replace function defense_targets(p_id uuid, p_limit int default 20, p_pseudo text default null)
returns table (
  player_id uuid, pseudo text, level int, badge text,
  wlen int, version int, wins int, losses int,
  taunt int, rate_sum int, rate_count int, cur_wins int, cur_losses int,
  premiere text
) language sql security definer stable as $$
  select masque(d.player_id), d.pseudo, d.level, d.badge, d.wlen, d.version, d.wins, d.losses,
         d.taunt, d.rate_sum, d.rate_count, d.cur_wins, d.cur_losses,
         defense_premiere(d.word)
    from defenses d
   where d.player_id <> p_id
     and (p_pseudo is null or lower(d.pseudo) = lower(btrim(p_pseudo)))
     and not exists (
       select 1 from defense_attacks a
        where a.defender_id = d.player_id and a.attacker_id = p_id and a.version = d.version)
   order by d.updated_at desc
   limit greatest(1, least(coalesce(p_limit, 20), 50));
$$;
grant execute on function defense_targets(uuid,int,text) to anon, authenticated;

create or replace function defense_attack(p_id uuid, p_pseudo text, p_target uuid)
returns table (word text, wlen int, version int, pseudo text) language plpgsql security definer as $$
declare d defenses; v_t uuid := defense_cible(p_target);
begin
  if v_t is null then raise exception 'introuvable'; end if;
  if p_id = v_t then raise exception 'soi-meme'; end if;
  select * into d from defenses where player_id = v_t for update;
  begin
    insert into defense_attacks (defender_id, attacker_id, attacker_pseudo, version, word, defender_pseudo)
    values (v_t, p_id, p_pseudo, d.version, d.word, d.pseudo);
  exception when unique_violation then
    raise exception 'deja-tente';
  end;
  return query select d.word, d.wlen, d.version, d.pseudo;
end $$;

drop function if exists defense_report(uuid,uuid,int,int,boolean);
create or replace function defense_report(
  p_id uuid, p_target uuid, p_version int, p_tries int, p_won boolean
) returns table (cur_wins int, cur_losses int, deja boolean)
language plpgsql security definer as $$
declare v_done boolean; v_deja boolean := false; v_t uuid := defense_cible(p_target);
begin
  select a.done into v_done from defense_attacks a
   where a.defender_id = v_t and a.attacker_id = p_id and a.version = p_version;
  if v_done is null then raise exception 'introuvable'; end if;
  if v_done then
    v_deja := true;
  else
    update defense_attacks a
       set tries = greatest(0, least(coalesce(p_tries,0), 6)), won = coalesce(p_won,false), done = true
     where a.defender_id = v_t and a.attacker_id = p_id and a.version = p_version;
    if p_won then
      update defenses d set losses = d.losses + 1,
                            cur_losses = d.cur_losses + (case when d.version = p_version then 1 else 0 end),
                            updated_at = now()
       where d.player_id = v_t;
    else
      update defenses d set wins = d.wins + 1,
                            cur_wins = d.cur_wins + (case when d.version = p_version then 1 else 0 end)
       where d.player_id = v_t;
    end if;
  end if;
  return query select d.cur_wins, d.cur_losses, v_deja
                 from defenses d where d.player_id = v_t and d.version = p_version;
end $$;
grant execute on function defense_report(uuid,uuid,int,int,boolean) to anon, authenticated;

create or replace function defense_rate(p_id uuid, p_target uuid, p_version int, p_stars int)
returns void language plpgsql security definer as $$
declare v_old int; v_new int; v_t uuid := defense_cible(p_target);
begin
  v_new := greatest(1, least(coalesce(p_stars,0), 5));
  select stars into v_old from defense_attacks
   where defender_id = v_t and attacker_id = p_id and version = p_version and done;
  if v_old is null then return; end if;
  update defense_attacks set stars = v_new
   where defender_id = v_t and attacker_id = p_id and version = p_version;
  update defenses
     set rate_sum   = rate_sum   + v_new - coalesce(v_old,0),
         rate_count = rate_count + (case when coalesce(v_old,0) = 0 then 1 else 0 end)
   where player_id = v_t and version = p_version;
end $$;

create or replace function defense_history(p_id uuid, p_limit int default 40)
returns table (
  defender_id uuid, pseudo text, tries int, won boolean, created_at timestamptz,
  word text, actuel boolean
) language sql security definer stable as $$
  select masque(a.defender_id), coalesce(d.pseudo, a.defender_pseudo, 'Anonyme'), a.tries, a.won, a.created_at,
         a.word, (d.version is not distinct from a.version)
    from defense_attacks a
    left join defenses d on d.player_id = a.defender_id
   where a.attacker_id = p_id and a.done
   order by a.created_at desc
   limit greatest(1, least(coalesce(p_limit, 40), 100));
$$;

-- ---------- Battle Royale : les joueurs de la salle masqués ----------
drop function if exists royale_state(text);
create or replace function royale_state(p_code text)
returns table (
  id text, status text, is_public boolean, words text[], manche int, manche_at timestamptz,
  pause_jusqu timestamptz,
  player_id uuid, pseudo text, level int, badge text, fantome boolean,
  scores int[], essais int[], temps_ms int[], total int, emote text, emote_at timestamptz,
  moves text, moves_manche int, pret boolean, present boolean, maintenant timestamptz
) language sql security definer stable as $$
  select r.id, r.status, r.is_public, r.words, r.manche, r.manche_at, r.pause_jusqu,
         masque(p.player_id), p.pseudo, p.level, p.badge, p.fantome,
         p.scores, p.essais, p.temps_ms, p.total, p.emote, p.emote_at,
         p.moves, p.moves_manche, coalesce(p.pret, false),
         p.fantome or p.vu_at >= now() - interval '60 seconds', now()
    from royale_rooms r
    join royale_players p on p.room_id = r.id
   where r.id = upper(btrim(p_code))
   order by p.total desc, p.joined_at asc;
$$;

-- ---------- Changer son code de récupération ----------
-- Tout ce qui appartient au compte passe sous un nouveau code ; l'ancien
-- est inscrit dans comptes_retires et refusé partout ensuite.
create or replace function compte_nouveau_code(p_id uuid)
returns uuid language plpgsql security definer as $$
declare v_new uuid := gen_random_uuid(); v_cols text;
begin
  if p_id is null or not exists (select 1 from profiles where id = p_id) then raise exception 'introuvable'; end if;
  if exists (select 1 from comptes_retires where id = p_id) then raise exception 'code-change'; end if;
  -- le profil change de code ; si une autre table s'y rattache par une clé
  -- étrangère (base créée à la main), on passe par une copie
  begin
    update profiles set id = v_new where id = p_id;
  exception when foreign_key_violation then
    select string_agg(quote_ident(column_name), ', ' order by ordinal_position) into v_cols
      from information_schema.columns
     where table_schema = 'public' and table_name = 'profiles'
       and column_name <> 'id' and is_generated = 'NEVER';
    execute format('insert into profiles (id, %s) select %L, %s from profiles where id = %L', v_cols, v_new, v_cols, p_id);
  end;
  execute format('update daily_results set player_id = %L where player_id::text = %L', v_new, p_id::text);
  update defenses         set player_id   = v_new where player_id   = p_id;
  update defense_attacks  set defender_id = v_new where defender_id = p_id;
  update defense_attacks  set attacker_id = v_new where attacker_id = p_id;
  update duels            set p1_id = v_new where p1_id = p_id;
  update duels            set p2_id = v_new where p2_id = p_id;
  update royale_players   set player_id = v_new where player_id = p_id;
  update race_records     set player_id = v_new where player_id = p_id;
  update memo_records     set player_id = v_new where player_id = p_id;
  update traineau_records set player_id = v_new where player_id = p_id;
  update app_admins       set player_id = v_new where player_id = p_id;
  update perso_suggestions set author_id = v_new where author_id = p_id;
  delete from profiles where id = p_id;
  insert into comptes_retires (id) values (p_id);
  return v_new;
end $$;

-- Le pronom d'un autre joueur (textes du Duel) : lu par son masque, sans
-- rien révéler d'autre de son profil.
create or replace function profil_pronom(p_pub uuid) returns text
language sql security definer stable as $$
  select case when data->>'pronom' = 'elle' then 'elle' else 'il' end from profiles where pub = p_pub limit 1;
$$;
grant execute on function profil_pronom(uuid)                                          to anon, authenticated;
grant execute on function profil_lire(uuid)                                            to anon, authenticated;
grant execute on function profil_ecrire(uuid,text,int,int,int,int,text,jsonb,timestamptz) to anon, authenticated;
grant execute on function jour_ecrire(uuid,text,text,text,int,boolean)                  to anon, authenticated;
grant execute on function jour_mes_resultats(uuid,text,text,int)                        to anon, authenticated;
grant execute on function admin_joueurs(uuid,text)                                      to anon, authenticated;
grant execute on function admin_fiche(uuid,uuid)                                        to anon, authenticated;
grant execute on function admin_jours(uuid,uuid,text)                                   to anon, authenticated;
grant execute on function compte_nouveau_code(uuid)                                     to anon, authenticated;

-- =====================================================================
-- v2.13 — Battle Royale : absents, partie rapide, sortie de salle
--
-- 1. Absent = plus de signe de vie depuis 30 s (le jeu en envoie toutes
--    les 8 s). Un absent ne bloque pas le vote, n'occupe plus de place pour
--    la partie rapide, et n'importe quel joueur présent peut le retirer
--    (royale_retirer). Au bout de 2 min, il est retiré d'office. S'il
--    revient, son jeu le réinscrit tout seul tant que la salle attend.
-- 2. Partie rapide : on rejoint toute salle publique où quelqu'un ATTEND
--    VRAIMENT (présent), quel que soit son âge — avant, seules les salles
--    de moins de 3 min étaient proposées, et un joueur qui patientait
--    depuis plus longtemps restait seul pendant que les nouveaux venus
--    ouvraient d'autres salles. La plus remplie passe en premier.
-- 3. Les salles d'attente abandonnées (personne depuis 1 h) sont effacées.
-- =====================================================================
create or replace function royale_purger(p_code text) returns void
language sql security definer as $$
  delete from royale_players p using royale_rooms r
   where r.id = upper(btrim(p_code)) and r.status = 'waiting' and p.room_id = r.id
     and not p.fantome and p.vu_at < now() - interval '2 minutes';
$$;
revoke execute on function royale_purger(text) from public, anon, authenticated;

create or replace function royale_peut_lancer(p_code text)
returns boolean language sql security definer stable as $$
  select count(*) > 0
     and (case when count(*) >= 4 then bool_or(coalesce(pret, false))
               else bool_and(coalesce(pret, false)) end)
    from royale_players
   where room_id = upper(btrim(p_code)) and not fantome
     and vu_at >= now() - interval '30 seconds';
$$;
revoke execute on function royale_peut_lancer(text) from public, anon, authenticated;

create or replace function royale_demarrer(p_code text)
returns void language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); v_nb int; i int;
        v_noms text[] := array['Ombre','Écho','Mirage','Spectre'];
begin
  perform 1 from royale_rooms where id = v_code and status = 'waiting' for update;
  if not found then return; end if;
  delete from royale_players
   where room_id = v_code and not fantome and vu_at < now() - interval '30 seconds';
  select count(*) into v_nb from royale_players where room_id = v_code;
  i := 0;
  while v_nb < 4 loop
    i := i + 1;
    insert into royale_players (room_id, player_id, pseudo, level, badge, fantome)
    values (v_code, md5(v_code || ':fantome:' || i)::uuid, v_noms[i] || ' 🤖', 1 + (i * 2), '🤖', true)
    on conflict do nothing;
    v_nb := v_nb + 1;
  end loop;
  update royale_rooms
     set status = 'playing', manche = 1, started_at = now(), manche_at = now()
   where id = v_code;
end $$;
revoke execute on function royale_demarrer(text) from public, anon, authenticated;

create or replace function royale_lobby(p_code text, p_id uuid, p_pret boolean)
returns text language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code));
begin
  if not exists (select 1 from royale_rooms where id = v_code and status = 'waiting') then return 'ferme'; end if;
  update royale_players set vu_at = now(), pret = coalesce(p_pret, pret)
   where room_id = v_code and player_id = p_id and not fantome;
  if not found then return 'absent'; end if;
  perform royale_purger(v_code);
  if royale_peut_lancer(v_code) then perform royale_demarrer(v_code); return 'lance'; end if;
  return 'ok';
end $$;
grant execute on function royale_lobby(text,uuid,boolean) to anon, authenticated;

-- Retirer un joueur ABSENT (désigné par son masque) : réservé à un joueur
-- présent de la même salle, et sans effet sur un joueur présent.
create or replace function royale_retirer(p_code text, p_id uuid, p_cible uuid)
returns text language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); v_n int;
begin
  if not exists (select 1 from royale_rooms where id = v_code and status = 'waiting') then return 'ferme'; end if;
  update royale_players set vu_at = now()
   where room_id = v_code and player_id = p_id and not fantome;
  if not found then return 'absent'; end if;
  delete from royale_players
   where room_id = v_code and not fantome and masque(player_id) = p_cible and player_id <> p_id
     and vu_at < now() - interval '30 seconds';
  get diagnostics v_n = row_count;
  if v_n = 0 then return 'present'; end if;
  if royale_peut_lancer(v_code) then perform royale_demarrer(v_code); return 'lance'; end if;
  return 'ok';
end $$;
grant execute on function royale_retirer(text,uuid,uuid) to anon, authenticated;

create or replace function royale_quick(
  p_id uuid, p_pseudo text, p_level int, p_badge text, p_words text[]
) returns text language plpgsql security definer as $$
declare v_code text;
begin
  -- ménage : salles d'attente sans personne depuis 1 h
  delete from royale_rooms r
   where r.status = 'waiting' and r.created_at < now() - interval '1 hour'
     and not exists (select 1 from royale_players p
                      where p.room_id = r.id and not p.fantome and p.vu_at >= now() - interval '1 hour');
  select r.id into v_code
    from royale_rooms r
   where r.status = 'waiting' and r.is_public
     and exists (select 1 from royale_players p
                  where p.room_id = r.id and not p.fantome and p.vu_at >= now() - interval '30 seconds')
     and (select count(*) from royale_players p
           where p.room_id = r.id and not p.fantome and p.vu_at >= now() - interval '30 seconds') < 4
   order by (select count(*) from royale_players p
              where p.room_id = r.id and not p.fantome and p.vu_at >= now() - interval '30 seconds') desc,
            r.created_at asc
   limit 1
     for update skip locked;
  if v_code is null then
    return royale_create(p_id, p_pseudo, p_level, p_badge, p_words, true);
  end if;
  perform royale_purger(v_code);
  -- une place tenue par un absent se libère pour le nouveau venu
  delete from royale_players
   where room_id = v_code and not fantome and vu_at < now() - interval '30 seconds'
     and (select count(*) from royale_players q where q.room_id = v_code and not q.fantome) >= 4;
  perform royale_inscrire(v_code, p_id, p_pseudo, p_level, p_badge);
  return v_code;
end $$;
grant execute on function royale_quick(uuid,text,int,text,text[]) to anon, authenticated;

-- Rejoindre par code : une salle « pleine » d'absents ne l'est plus.
create or replace function royale_join(
  p_code text, p_id uuid, p_pseudo text, p_level int, p_badge text
) returns text language plpgsql security definer as $$
declare v_code text := upper(btrim(p_code)); v_statut text; v_nb int;
begin
  select status into v_statut from royale_rooms where id = v_code;
  if v_statut is null then return 'introuvable'; end if;
  if v_statut <> 'waiting' then
    if exists (select 1 from royale_players where room_id = v_code and player_id = p_id)
      then return 'ok'; end if;
    return 'commencee';
  end if;
  perform royale_purger(v_code);
  if not exists (select 1 from royale_players where room_id = v_code and player_id = p_id) then
    select count(*) into v_nb from royale_players where room_id = v_code and not fantome;
    if v_nb >= 4 then
      delete from royale_players
       where ctid in (select ctid from royale_players
                       where room_id = v_code and not fantome and vu_at < now() - interval '30 seconds'
                       order by vu_at limit 1);
      select count(*) into v_nb from royale_players where room_id = v_code and not fantome;
      if v_nb >= 4 then return 'pleine'; end if;
    end if;
  end if;
  perform royale_inscrire(v_code, p_id, p_pseudo, p_level, p_badge);
  return 'ok';
end $$;
grant execute on function royale_join(text,uuid,text,int,text) to anon, authenticated;

drop function if exists royale_state(text);
create or replace function royale_state(p_code text)
returns table (
  id text, status text, is_public boolean, words text[], manche int, manche_at timestamptz,
  pause_jusqu timestamptz,
  player_id uuid, pseudo text, level int, badge text, fantome boolean,
  scores int[], essais int[], temps_ms int[], total int, emote text, emote_at timestamptz,
  moves text, moves_manche int, pret boolean, present boolean, maintenant timestamptz
) language sql security definer stable as $$
  select r.id, r.status, r.is_public, r.words, r.manche, r.manche_at, r.pause_jusqu,
         masque(p.player_id), p.pseudo, p.level, p.badge, p.fantome,
         p.scores, p.essais, p.temps_ms, p.total, p.emote, p.emote_at,
         p.moves, p.moves_manche, coalesce(p.pret, false),
         p.fantome or p.vu_at >= now() - interval '30 seconds', now()
    from royale_rooms r
    join royale_players p on p.room_id = r.id
   where r.id = upper(btrim(p_code))
   order by p.total desc, p.joined_at asc;
$$;
grant execute on function royale_state(text) to anon, authenticated;

-- =====================================================================
-- v2.14 — Demandes de récupération de compte
--
-- Un joueur qui a perdu son code (téléphone changé, données du navigateur
-- effacées, appli installée qui ne partage pas le stockage du navigateur…)
-- demande depuis le jeu à récupérer son compte, en donnant son ancien
-- pseudo et un message libre. L'administrateur retrouve le compte d'après
-- le pseudo et le rend : le compte reçoit alors un NOUVEAU code (l'ancien
-- est retiré, comme avec « Changer mon code »), que seul l'appareil qui a
-- fait la demande reçoit. Le jeu l'applique tout seul, et ce qui a été
-- joué entre-temps sur cet appareil est fusionné dans le compte retrouvé.
-- Les demandes traitées sont effacées après 30 jours, celles restées sans
-- réponse après 90.
-- =====================================================================
create table if not exists compte_demandes (
  id          bigint generated always as identity primary key,
  demandeur   uuid not null,                 -- code du profil de l'appareil qui demande
  pseudo      text not null,                 -- pseudo du compte perdu
  message     text,
  statut      text not null default 'attente' check (statut in ('attente','accepte','refuse')),
  nouveau_code uuid,                         -- remis au seul demandeur, puis effacé
  created_at  timestamptz not null default now(),
  traite_at   timestamptz
);
create index if not exists compte_demandes_demandeur_idx on compte_demandes (demandeur);
alter table compte_demandes enable row level security;
revoke all on compte_demandes from anon, authenticated;

create or replace function compte_demander(p_id uuid, p_pseudo text, p_message text)
returns text language plpgsql security definer as $$
declare v_pseudo text := btrim(coalesce(p_pseudo, '')); v_msg text := btrim(coalesce(p_message, ''));
begin
  delete from compte_demandes
   where (statut <> 'attente' and traite_at < now() - interval '30 days')
      or (statut = 'attente' and created_at < now() - interval '90 days');
  if p_id is null then return 'invalide'; end if;
  if exists (select 1 from comptes_retires where id = p_id) then return 'code-change'; end if;
  if char_length(v_pseudo) < 2 or char_length(v_pseudo) > 24 then return 'pseudo'; end if;
  if char_length(v_msg) > 400 then return 'message'; end if;
  if (select count(*) from compte_demandes where demandeur = p_id and created_at > now() - interval '24 hours') >= 3 then
    return 'trop';
  end if;
  update compte_demandes set pseudo = v_pseudo, message = nullif(v_msg, ''), created_at = now()
   where demandeur = p_id and statut = 'attente';
  if not found then
    insert into compte_demandes (demandeur, pseudo, message) values (p_id, v_pseudo, nullif(v_msg, ''));
  end if;
  return 'ok';
end $$;

-- Où en est ma demande ? Le nouveau code n'est rendu qu'au demandeur.
create or replace function compte_demande_etat(p_id uuid)
returns table (statut text, pseudo text, created_at timestamptz, code uuid)
language sql security definer stable as $$
  select d.statut, d.pseudo, d.created_at, case when d.statut = 'accepte' then d.nouveau_code end
    from compte_demandes d
   where d.demandeur = p_id
   order by d.created_at desc
   limit 1;
$$;

-- Le compte est récupéré sur l'appareil : on oublie la demande (et le code).
create or replace function compte_demande_fin(p_id uuid)
returns void language sql security definer as $$
  delete from compte_demandes where demandeur = p_id and statut <> 'attente';
$$;

-- Administration : les demandes en attente, avec ce que l'on sait de
-- l'appareil qui demande (son profil actuel, souvent tout neuf).
create or replace function admin_demandes(p_admin uuid)
returns table (id bigint, pseudo text, message text, created_at timestamptz,
               appareil_pseudo text, appareil_xp int, appareil_parties int)
language plpgsql security definer stable as $$
begin
  if not is_admin(p_admin) then return; end if;
  return query
  select d.id, d.pseudo, d.message, d.created_at, p.pseudo::text, p.xp::int, p.games::int
    from compte_demandes d
    left join profiles p on p.id = d.demandeur
   where d.statut = 'attente'
   order by d.created_at asc
   limit 100;
end $$;

-- Rendre un compte (p_pub = masque du compte retrouvé) ou refuser (p_pub null).
create or replace function admin_demande_traiter(p_admin uuid, p_demande bigint, p_pub uuid)
returns text language plpgsql security definer as $$
declare d compte_demandes; v_cible uuid; v_new uuid;
begin
  if not is_admin(p_admin) then return 'interdit'; end if;
  select * into d from compte_demandes where id = p_demande and statut = 'attente' for update;
  if d.id is null then return 'deja'; end if;
  if p_pub is null then
    update compte_demandes set statut = 'refuse', traite_at = now() where id = d.id;
    return 'refuse';
  end if;
  select id into v_cible from profiles where pub = p_pub;
  if v_cible is null then return 'introuvable'; end if;
  if v_cible = d.demandeur then return 'meme'; end if;
  v_new := compte_nouveau_code(v_cible);     -- l'ancien code ne marche plus nulle part
  update compte_demandes set statut = 'accepte', nouveau_code = v_new, traite_at = now() where id = d.id;
  return 'accepte';
end $$;

grant execute on function compte_demander(uuid,text,text)              to anon, authenticated;
grant execute on function compte_demande_etat(uuid)                    to anon, authenticated;
grant execute on function compte_demande_fin(uuid)                     to anon, authenticated;
grant execute on function admin_demandes(uuid)                         to anon, authenticated;
grant execute on function admin_demande_traiter(uuid,bigint,uuid)      to anon, authenticated;

-- =====================================================================
-- v2.15 — DOUBLONS : fusion proposée à l'administrateur, pseudos uniques
--
-- 1. admin_doublons liste les comptes qui portent le même pseudo.
--    L'administrateur choisit : fusionner (même personne) ou laisser
--    (deux personnes : la paire n'est plus proposée).
-- 2. admin_fusionner garde un compte et y verse l'autre. Les tables sont
--    réunies ici ; le détail du profil (badges, jetons, achats…) est mis de
--    côté dans compte_fusions et ajouté par le jeu lui-même à sa prochaine
--    ouverture, avec les mêmes règles que d'habitude (Profile.mergeRemote).
--    Le code du compte absorbé est retiré ; pendant 90 jours, l'appareil qui
--    l'utilisait passe tout seul au compte gardé (compte_suivi).
-- 3. Un pseudo déjà porté est refusé, à l'enregistrement comme au
--    changement. Les doublons existants gardent le leur.
-- =====================================================================

-- « Phil », « phil », « PHIL_ » et « Phïl » sont le même pseudo.
create or replace function pseudo_cle(p text) returns text
language sql immutable as $$
  select regexp_replace(translate(lower(coalesce(p, '')),
    'àâäáãåçéèêëíìîïñóòôöõúùûüýÿÀÂÄÁÃÅÇÉÈÊËÍÌÎÏÑÓÒÔÖÕÚÙÛÜÝ',
    'aaaaaaceeeeiiiinooooouuuuyyaaaaaaceeeeiiiinooooouuuuy'), '[[:space:]._''-]+', '', 'g')
$$;
create index if not exists profiles_pseudo_cle_idx on profiles (pseudo_cle(pseudo));

-- Pris par quelqu'un d'autre ? Un compte jamais joué et abandonné depuis
-- 30 jours ne bloque pas un pseudo.
create or replace function pseudo_pris(p_pseudo text, p_id uuid) returns boolean
language sql security definer stable as $$
  select pseudo_cle(p_pseudo) <> '' and exists (
    select 1 from profiles
     where pseudo_cle(pseudo) = pseudo_cle(p_pseudo) and id is distinct from p_id
       and (coalesce(games, 0) > 0 or coalesce(xp, 0) > 0 or updated_at > now() - interval '30 days'));
$$;
revoke execute on function pseudo_pris(text,uuid) from public, anon, authenticated;

-- Pour le jeu : 'libre' ou 'pris'. Le pseudo que l'on porte déjà reste à soi.
create or replace function pseudo_etat(p_id uuid, p_pseudo text) returns text
language sql security definer stable as $$
  select case when pseudo_cle(p_pseudo) = (select pseudo_cle(pseudo) from profiles where id = p_id) then 'libre'
              when pseudo_pris(p_pseudo, p_id) then 'pris' else 'libre' end;
$$;

create or replace function profil_ecrire(
  p_id uuid, p_pseudo text, p_xp int, p_games int, p_wins int, p_level int,
  p_badge text, p_data jsonb, p_updated_at timestamptz
) returns void language plpgsql security definer as $$
declare v_pseudo text := left(btrim(coalesce(p_pseudo, '')), 24); v_avant text;
begin
  if p_id is null then return; end if;
  if exists (select 1 from comptes_retires where id = p_id) then raise exception 'code-change'; end if;
  select pseudo into v_avant from profiles where id = p_id;
  if pseudo_cle(v_pseudo) <> '' and pseudo_cle(v_pseudo) is distinct from pseudo_cle(v_avant) then
    -- deux joueurs qui prennent le même pseudo au même instant : un seul l'aura
    perform pg_advisory_xact_lock(hashtext('pseudo:' || pseudo_cle(v_pseudo)));
    if pseudo_pris(v_pseudo, p_id) then v_pseudo := coalesce(v_avant, ''); end if;
  end if;
  insert into profiles (id, pseudo, xp, games, wins, level, badge, data, updated_at)
  values (p_id, v_pseudo, greatest(0, coalesce(p_xp, 0)), greatest(0, coalesce(p_games, 0)),
          greatest(0, coalesce(p_wins, 0)), greatest(1, coalesce(p_level, 1)), left(p_badge, 16),
          p_data, coalesce(p_updated_at, now()))
  on conflict (id) do update
    set pseudo = excluded.pseudo, xp = excluded.xp, games = excluded.games, wins = excluded.wins,
        level = excluded.level, badge = excluded.badge, data = excluded.data, updated_at = excluded.updated_at;
end $$;

-- ---------- Fusion ----------
create table if not exists compte_fusions (
  absorbe  uuid primary key,
  cible    uuid not null,
  xp int, games int, wins int, data jsonb,
  prise    boolean default false,      -- le détail a rejoint le compte gardé
  suivi    boolean default true,       -- l'ancien appareil peut encore suivre
  at       timestamptz default now()
);
create index if not exists compte_fusions_cible_idx on compte_fusions (cible);
alter table compte_fusions enable row level security;
revoke all on compte_fusions from anon, authenticated;

create table if not exists doublons_ignores (cle text primary key, pubs uuid[] not null, at timestamptz default now());
alter table doublons_ignores enable row level security;
revoke all on doublons_ignores from anon, authenticated;

-- Changer son code : les fusions suivent le compte, mais plus les anciens
-- appareils (on change de code justement pour couper l'accès).
create or replace function compte_nouveau_code(p_id uuid)
returns uuid language plpgsql security definer as $$
declare v_new uuid := gen_random_uuid(); v_cols text;
begin
  if p_id is null or not exists (select 1 from profiles where id = p_id) then raise exception 'introuvable'; end if;
  if exists (select 1 from comptes_retires where id = p_id) then raise exception 'code-change'; end if;
  -- le profil change de code ; si une autre table s'y rattache par une clé
  -- étrangère (base créée à la main), on passe par une copie
  begin
    update profiles set id = v_new where id = p_id;
  exception when foreign_key_violation then
    select string_agg(quote_ident(column_name), ', ' order by ordinal_position) into v_cols
      from information_schema.columns
     where table_schema = 'public' and table_name = 'profiles'
       and column_name <> 'id' and is_generated = 'NEVER';
    execute format('insert into profiles (id, %s) select %L, %s from profiles where id = %L', v_cols, v_new, v_cols, p_id);
  end;
  execute format('update daily_results set player_id = %L where player_id::text = %L', v_new, p_id::text);
  update defenses         set player_id   = v_new where player_id   = p_id;
  update defense_attacks  set defender_id = v_new where defender_id = p_id;
  update defense_attacks  set attacker_id = v_new where attacker_id = p_id;
  update duels            set p1_id = v_new where p1_id = p_id;
  update duels            set p2_id = v_new where p2_id = p_id;
  update royale_players   set player_id = v_new where player_id = p_id;
  update race_records     set player_id = v_new where player_id = p_id;
  update memo_records     set player_id = v_new where player_id = p_id;
  update traineau_records set player_id = v_new where player_id = p_id;
  update app_admins       set player_id = v_new where player_id = p_id;
  update perso_suggestions set author_id = v_new where author_id = p_id;
  update compte_fusions   set cible = v_new, suivi = false where cible = p_id;
  delete from profiles where id = p_id;
  insert into comptes_retires (id) values (p_id);
  return v_new;
end $$;

create or replace function comptes_fusionner(p_garde uuid, p_absorbe uuid)
returns text language plpgsql security definer as $$
declare g profiles; a profiles;
begin
  if p_garde is null or p_absorbe is null or p_garde = p_absorbe then return 'meme'; end if;
  select * into g from profiles where id = p_garde for update;
  select * into a from profiles where id = p_absorbe for update;
  if g.id is null or a.id is null then return 'introuvable'; end if;
  -- un compte d'administrateur donnerait ses droits à l'autre appareil
  if is_admin(p_garde) or is_admin(p_absorbe) then return 'admin'; end if;

  insert into compte_fusions (absorbe, cible, xp, games, wins, data)
  values (a.id, g.id, a.xp, a.games, a.wins, a.data) on conflict (absorbe) do nothing;
  update compte_fusions set cible = g.id where cible = a.id;

  update profiles set
    pseudo = coalesce(nullif(btrim(g.pseudo), ''), a.pseudo),
    xp = greatest(g.xp, a.xp), games = greatest(g.games, a.games), wins = greatest(g.wins, a.wins),
    level = greatest(g.level, a.level), updated_at = greatest(g.updated_at, a.updated_at),
    elo = case when coalesce(a.elo_games, 0) > coalesce(g.elo_games, 0) then a.elo else g.elo end,
    elo_games = greatest(coalesce(g.elo_games, 0), coalesce(a.elo_games, 0))
   where id = g.id;

  -- résultats du jour : le compte gardé l'emporte s'il a joué le même jour
  execute format('delete from daily_results x where x.player_id::text = %L and exists
                   (select 1 from daily_results y where y.player_id::text = %L and y.game = x.game and y.day = x.day)', a.id::text, g.id::text);
  execute format('update daily_results set player_id = %L where player_id::text = %L', g.id, a.id::text);

  -- Défense : un seul mot par joueur
  if exists (select 1 from defenses where player_id = g.id) then
    delete from defense_attacks where defender_id = a.id;
    delete from defenses where player_id = a.id;
  else
    delete from defense_attacks where defender_id = a.id and attacker_id = g.id;
    update defenses set player_id = g.id where player_id = a.id;
    update defense_attacks set defender_id = g.id where defender_id = a.id;
  end if;
  delete from defense_attacks x where x.attacker_id = a.id and (x.defender_id = g.id or exists
    (select 1 from defense_attacks y where y.attacker_id = g.id and y.defender_id = x.defender_id and y.version = x.version));
  update defense_attacks set attacker_id = g.id where attacker_id = a.id;

  delete from duels where (p1_id = a.id and p2_id = g.id) or (p1_id = g.id and p2_id = a.id);
  update duels set p1_id = g.id where p1_id = a.id;
  update duels set p2_id = g.id where p2_id = a.id;

  delete from royale_players x where x.player_id = a.id
     and exists (select 1 from royale_players y where y.player_id = g.id and y.room_id = x.room_id);
  update royale_players set player_id = g.id where player_id = a.id;

  update race_records set player_id = g.id where player_id = a.id;
  -- records : le meilleur des deux (Mémorisation : le plus petit temps)
  delete from memo_records x using memo_records y where x.player_id in (a.id, g.id) and y.player_id in (a.id, g.id)
     and x.player_id <> y.player_id and (x.secondes > y.secondes or (x.secondes = y.secondes and x.player_id = a.id));
  update memo_records set player_id = g.id where player_id = a.id;
  delete from traineau_records x using traineau_records y where x.player_id in (a.id, g.id) and y.player_id in (a.id, g.id)
     and x.player_id <> y.player_id and x.saison = y.saison and (x.score < y.score or (x.score = y.score and x.player_id = a.id));
  update traineau_records set player_id = g.id where player_id = a.id;

  update perso_suggestions set author_id = g.id where author_id = a.id;
  delete from compte_demandes where demandeur = a.id;
  delete from profiles where id = a.id;
  insert into comptes_retires (id) values (a.id) on conflict do nothing;
  return 'ok';
end $$;
revoke execute on function comptes_fusionner(uuid,uuid) from public, anon, authenticated;

-- L'appareil d'un compte absorbé : quel est le compte gardé ? (il faut
-- connaître l'ancien code, que seul cet appareil possède)
create or replace function compte_suivi(p_id uuid) returns uuid
language sql security definer stable as $$
  select f.cible from compte_fusions f join profiles p on p.id = f.cible
   where f.absorbe = p_id and f.suivi and f.at > now() - interval '90 days';
$$;

-- Le compte gardé : ce qui reste à y ajouter, puis « c'est fait ».
create or replace function compte_fusions_lire(p_id uuid)
returns table (n bigint, xp int, games int, wins int, data jsonb)
language sql security definer stable as $$
  select extract(epoch from f.at)::bigint, f.xp, f.games, f.wins, f.data
    from compte_fusions f where f.cible = p_id and not f.prise;
$$;
create or replace function compte_fusions_fin(p_id uuid) returns void
language sql security definer as $$
  update compte_fusions set prise = true, data = null where cible = p_id and not prise;
$$;

-- Compte rendu après une demande : le profil provisoire de l'appareil,
-- déjà ajouté par le jeu, ne doit pas rester en double.
create or replace function compte_demande_fin(p_id uuid)
returns void language plpgsql security definer as $$
declare v_code uuid;
begin
  select nouveau_code into v_code from compte_demandes
   where demandeur = p_id and statut = 'accepte' order by created_at desc limit 1;
  delete from compte_demandes where demandeur = p_id and statut <> 'attente';
  if v_code is not null and v_code <> p_id then perform comptes_fusionner(v_code, p_id); end if;
end $$;

-- ---------- Administration ----------
create or replace function admin_doublons(p_admin uuid)
returns table (cle text, pub uuid, pseudo text, level int, xp int, games int, wins int, badge text,
               updated_at timestamptz, jours jsonb, est_admin boolean)
language plpgsql security definer stable as $$
begin
  if not is_admin(p_admin) then return; end if;
  return query
  with t as (select pseudo_cle(p.pseudo) as k, p.* from profiles p where pseudo_cle(p.pseudo) <> ''),
  gr as (select t.k, max(t.updated_at) as recent, array_agg(t.pub) as pubs from t group by t.k having count(*) > 1)
  select t.k, t.pub, t.pseudo::text, t.level::int, t.xp::int, t.games::int, t.wins::int, t.badge::text, t.updated_at,
         case when jsonb_typeof(t.data->'b'->'days') = 'array' then t.data->'b'->'days' else '[]'::jsonb end, is_admin(t.id)
    from gr join t on t.k = gr.k
    left join doublons_ignores i on i.cle = gr.k
   where i.cle is null or not (gr.pubs <@ i.pubs)
   order by gr.recent desc nulls last, t.k, t.xp desc nulls last, t.updated_at desc nulls last
   limit 300;
end $$;

create or replace function admin_fusionner(p_admin uuid, p_garde uuid, p_absorbe uuid)
returns text language plpgsql security definer as $$
declare g profiles; a profiles;
begin
  if not is_admin(p_admin) then return 'interdit'; end if;
  select * into g from profiles where pub = p_garde;
  select * into a from profiles where pub = p_absorbe;
  if g.id is null or a.id is null then return 'introuvable'; end if;
  if pseudo_cle(g.pseudo) <> pseudo_cle(a.pseudo) then return 'differents'; end if;
  return comptes_fusionner(g.id, a.id);
end $$;

-- « Ce sont des personnes différentes » : plus proposé, sauf nouveau venu.
create or replace function admin_doublon_ignorer(p_admin uuid, p_cle text)
returns text language plpgsql security definer as $$
begin
  if not is_admin(p_admin) then return 'interdit'; end if;
  insert into doublons_ignores (cle, pubs)
  select p_cle, array_agg(pub) from profiles where pseudo_cle(pseudo) = p_cle having count(*) > 0
  on conflict (cle) do update set pubs = excluded.pubs, at = now();
  return 'ok';
end $$;

grant execute on function pseudo_etat(uuid,text)               to anon, authenticated;
grant execute on function compte_suivi(uuid)                   to anon, authenticated;
grant execute on function compte_fusions_lire(uuid)            to anon, authenticated;
grant execute on function compte_fusions_fin(uuid)             to anon, authenticated;
grant execute on function compte_demande_fin(uuid)             to anon, authenticated;
grant execute on function admin_doublons(uuid)                 to anon, authenticated;
grant execute on function admin_fusionner(uuid,uuid,uuid)      to anon, authenticated;
grant execute on function admin_doublon_ignorer(uuid,text)     to anon, authenticated;

-- =====================================================================
-- v2.16 — AUDIT DES COMPTES
--
-- 1. discord_annoncer était appelable par n'importe qui avec la clé
--    publique du jeu : on pouvait écrire ce qu'on voulait sur le serveur
--    Discord. Les fonctions internes sont maintenant fermées.
-- 2. Un appareil resté en arrière ne peut plus faire BAISSER l'XP, les
--    parties ou les victoires d'un compte. Un profil démesuré est refusé.
-- 3. Dans les classements, le pseudo vient du profil, plus de l'appareil :
--    on ne peut plus signer un score du nom d'un autre.
-- 4. Les profils vides (une simple visite) s'effacent après 30 jours.
-- =====================================================================
revoke execute on function discord_annoncer(text)   from public, anon, authenticated;
revoke execute on function discord_partie_duel()    from public, anon, authenticated;
revoke execute on function discord_partie_royale()  from public, anon, authenticated;
revoke execute on function duel_gc()                from public, anon, authenticated;
revoke execute on function is_admin(uuid)           from public, anon, authenticated;

create or replace function profil_ecrire(
  p_id uuid, p_pseudo text, p_xp int, p_games int, p_wins int, p_level int,
  p_badge text, p_data jsonb, p_updated_at timestamptz
) returns void language plpgsql security definer as $$
declare v_pseudo text := left(btrim(coalesce(p_pseudo, '')), 24); v_avant text;
begin
  if p_id is null then return; end if;
  if exists (select 1 from comptes_retires where id = p_id) then raise exception 'code-change'; end if;
  -- un vrai profil pèse quelques dizaines de Ko
  if octet_length(p_data::text) > 1000000 then raise exception 'trop-gros'; end if;
  select pseudo into v_avant from profiles where id = p_id;
  if pseudo_cle(v_pseudo) <> '' and pseudo_cle(v_pseudo) is distinct from pseudo_cle(v_avant) then
    -- deux joueurs qui prennent le même pseudo au même instant : un seul l'aura
    perform pg_advisory_xact_lock(hashtext('pseudo:' || pseudo_cle(v_pseudo)));
    if pseudo_pris(v_pseudo, p_id) then v_pseudo := coalesce(v_avant, ''); end if;
  end if;
  insert into profiles as p (id, pseudo, xp, games, wins, level, badge, data, updated_at)
  values (p_id, v_pseudo, greatest(0, coalesce(p_xp, 0)), greatest(0, coalesce(p_games, 0)),
          greatest(0, coalesce(p_wins, 0)), greatest(1, coalesce(p_level, 1)), left(p_badge, 16),
          p_data, least(coalesce(p_updated_at, now()), now()))
  on conflict (id) do update
    set pseudo = excluded.pseudo, badge = excluded.badge, data = excluded.data, updated_at = excluded.updated_at,
        level = case when excluded.xp >= coalesce(p.xp, 0) then excluded.level else p.level end,
        xp = greatest(excluded.xp, p.xp), games = greatest(excluded.games, p.games), wins = greatest(excluded.wins, p.wins);
  -- de temps en temps, le ménage des visites sans lendemain
  if random() < 0.005 then perform profils_vides_effacer(); end if;
end $$;

create or replace function profils_vides_effacer() returns int
language plpgsql security definer as $$
declare r record; n int := 0;
begin
  for r in select id from profiles
            where coalesce(games, 0) = 0 and coalesce(xp, 0) = 0 and coalesce(btrim(pseudo), '') = ''
              and updated_at < now() - interval '30 days'
              and id not in (select player_id from app_admins)
              and id not in (select demandeur from compte_demandes)
              and id not in (select cible from compte_fusions)
            limit 200
  loop
    begin
      delete from profiles where id = r.id; n := n + 1;
    exception when foreign_key_violation then null;      -- encore relié à un résultat : on le garde
    end;
  end loop;
  return n;
end $$;
revoke execute on function profils_vides_effacer() from public, anon, authenticated;

create or replace function pseudo_du_profil() returns trigger
language plpgsql security definer as $$
declare v text;
begin
  select coalesce(p.pseudo, '') into v from profiles p where p.id = new.player_id::text::uuid;
  if found then new.pseudo := v; end if;
  return new;
end $$;
revoke execute on function pseudo_du_profil() from public, anon, authenticated;
do $$
declare t text;
begin
  foreach t in array array['daily_results','memo_records','traineau_records','race_records','defenses'] loop
    execute format('drop trigger if exists pseudo_vrai on %I', t);
    execute format('create trigger pseudo_vrai before insert or update on %I for each row execute function pseudo_du_profil()', t);
  end loop;
end $$;

-- =====================================================================
-- v2.17 — COMPTES : code facile à noter, suppression, XP par appareil,
--         Quête sauvegardée, plafond d'XP, fusions annulables
-- =====================================================================
alter table profiles add column if not exists xp_jour date;
alter table profiles add column if not exists xp_plafond int;
alter table comptes_retires add column if not exists supprime boolean default false;
alter table compte_fusions add column if not exists avant jsonb;   -- de quoi annuler, 30 jours

-- ---------- 1. Code facile à noter : TIGRE-LUNE-4821-NEIGE ----------
-- 256 × 256 × 256 mots × 10 000 nombres : 170 milliards de codes. Les essais
-- ratés sont comptés pour tout le jeu : au-delà de 600 par heure, plus aucun
-- code n'est accepté jusqu'à l'heure suivante. Tomber au hasard sur un compte
-- prendrait des dizaines d'années.
create table if not exists codes_faciles (code text primary key, id uuid not null, at timestamptz default now());
create index if not exists codes_faciles_id_idx on codes_faciles (id);
alter table codes_faciles enable row level security;
revoke all on codes_faciles from anon, authenticated;
create table if not exists codes_rates (heure timestamptz primary key, n int not null default 0);
alter table codes_rates enable row level security;
revoke all on codes_rates from anon, authenticated;

create or replace function code_nouveau() returns text language plpgsql volatile as $$
declare
  -- toujours 256 mots : un octet tiré au sort en désigne un
  m text[] := string_to_array('TIGRE LION LOUP OURS RENARD LAPIN CHAT CHIEN CHEVAL PONEY ZEBRE GIRAFE PANDA KOALA SINGE LAMA BISON CERF BICHE HIBOU AIGLE FAUCON COLIBRI PINSON CANARD CYGNE COQ POULE TORTUE LEZARD DAUPHIN REQUIN BALEINE PHOQUE MORSE LOUTRE CASTOR BLAIREAU TAUPE SOURIS HAMSTER ABEILLE FOURMI CIGALE GRILLON PAPILLON CRABE HOMARD LUNE SOLEIL ETOILE COMETE PLANETE NUAGE PLUIE NEIGE ORAGE ECLAIR VENT BRISE BRUME AURORE AUBE MIDI SOIR NUIT HIVER ETE AUTOMNE PRINTEMPS MONTAGNE COLLINE VALLEE PLAINE DESERT FORET JUNGLE RIVIERE FLEUVE OCEAN MER LAC PLAGE FALAISE GROTTE VOLCAN GLACIER CASCADE PRAIRIE JARDIN OASIS LAGON ILE CAP CHENE SAPIN ERABLE SAULE PALMIER OLIVIER CEDRE BAMBOU LIERRE FOUGERE ROSE TULIPE LILAS VIOLETTE LAVANDE MUGUET JASMIN PIVOINE IRIS LOTUS TREFLE CACTUS POMME POIRE CERISE PRUNE PECHE ABRICOT FRAISE MURE CASSIS CITRON ORANGE MELON BANANE MANGUE ANANAS KIWI FIGUE DATTE RAISIN OLIVE TOMATE CAROTTE RADIS NAVET COURGE POIVRON GATEAU TARTE CREPE GAUFRE BISCUIT BRIOCHE PAIN MIEL SUCRE CACAO CARAMEL VANILLE MENTHE CANNELLE BASILIC SAFRAN CUIVRE ARGENT BRONZE ACIER MARBRE GRANIT CRISTAL RUBIS SAPHIR OPALE TOPAZE JADE PERLE AMBRE CORAIL PIANO GUITARE VIOLON HARPE FLUTE TAMBOUR TROMPETTE CLOCHE BATEAU VOILE ANCRE PHARE PORT PONT MOULIN CHATEAU TOUR PALAIS CABANE FERME VILLAGE TRAIN WAGON FUSEE AVION BALLON VELO TRAINEAU LIVRE PLUME CRAYON PINCEAU PAPIER CARTE BOUSSOLE LANTERNE BOUGIE MIROIR HORLOGE CLE COFFRE PANIER VALISE CHAPEAU ECHARPE MANTEAU BOTTE GANT PARAPLUIE ROBOT PIRATE CHEVALIER DRAGON LICORNE LUTIN MAGICIEN BERGER PILOTE JONGLEUR TABLE CHAISE LAMPE TAPIS RIDEAU FENETRE JOUET POUPEE TOUPIE DOMINO PUZZLE BILLE CERCEAU TRICOT BOUTON RUBAN VELOURS COTON LAINE SOIE FROMAGE BEURRE PATATE HARICOT', ' ');
  b bytea := decode(replace(gen_random_uuid()::text, '-', ''), 'hex');   -- hasard cryptographique
begin
  return m[get_byte(b, 0) + 1] || '-' || m[get_byte(b, 1) + 1] || '-'
      || lpad((((get_byte(b, 2) * 65536 + get_byte(b, 3) * 256 + get_byte(b, 4)) % 10000))::text, 4, '0')
      || '-' || m[get_byte(b, 5) + 1];
end $$;
revoke execute on function code_nouveau() from public, anon, authenticated;

-- Le code facile de son propre compte (créé à la première demande).
create or replace function compte_code_facile(p_id uuid) returns text
language plpgsql security definer as $$
declare v text;
begin
  if not exists (select 1 from profiles where id = p_id) then return null; end if;
  select code into v from codes_faciles where id = p_id order by at limit 1;
  for i in 1..5 loop
    exit when v is not null;
    insert into codes_faciles (code, id) values (code_nouveau(), p_id) on conflict do nothing returning code into v;
  end loop;
  return v;
end $$;

-- « tigre lune 4821 neige », « Tigre-Lune-4821-Neige » : tout passe.
create or replace function compte_par_code(p_code text) returns uuid
language plpgsql security definer as $$
declare v uuid; h timestamptz := date_trunc('hour', now());
begin
  if coalesce((select n from codes_rates where heure = h), 0) >= 600 then raise exception 'trop-essais'; end if;
  select id into v from codes_faciles
   where replace(code, '-', '') = upper(regexp_replace(pseudo_cle(p_code), '[^a-z0-9]', '', 'g')) limit 1;
  if v is null then
    insert into codes_rates (heure, n) values (h, 1) on conflict (heure) do update set n = codes_rates.n + 1;
    delete from codes_rates where heure < now() - interval '2 days';
  end if;
  return v;
end $$;

-- ---------- 2. XP additionnée par appareil, 3. plafond, Quête ----------
-- « cumul » = { xp|games|wins : { base, dev : { appareil : total gagné } } }.
-- Chaque appareil ne fait grandir que sa case : réunir deux versions, c'est
-- prendre le plus grand de chaque case, et le total est leur somme.
create or replace function cumul_total(c jsonb, k text) returns int
language sql immutable as $$
  select least(2000000000, coalesce(floor((c->k->>'base')::numeric), 0) + coalesce(
    (select sum(floor(value::numeric)) from jsonb_each_text(case when jsonb_typeof(c->k->'dev') = 'object' then c->k->'dev' else '{}' end)), 0))::int
$$;
create or replace function cumul_reunir(a jsonb, b jsonb) returns jsonb
language sql immutable as $$
  select case when jsonb_typeof(a) is distinct from 'object' then b when jsonb_typeof(b) is distinct from 'object' then a else (
    select jsonb_object_agg(k, jsonb_build_object(
      'base', greatest(coalesce((a->k->>'base')::numeric, 0), coalesce((b->k->>'base')::numeric, 0)),
      'dev', coalesce((select jsonb_object_agg(x.key, x.v) from (
          select key, max(value::numeric) as v from (
            select * from jsonb_each_text(coalesce(a->k->'dev', '{}')) union all select * from jsonb_each_text(coalesce(b->k->'dev', '{}'))) u
          group by key) x), '{}')))
    from unnest(array['xp','games','wins']) k) end
$$;

-- Ce qu'un appareil en retard ne doit pas effacer : les gains des autres
-- appareils, et une partie de Quête plus récente que la sienne.
create or replace function profil_data_reunir(avant jsonb, apres jsonb) returns jsonb
language plpgsql immutable as $$
declare r jsonb := apres; qa jsonb := avant->'quete'; qb jsonb := apres->'quete'; c jsonb;
begin
  if jsonb_typeof(apres) is distinct from 'object' then return apres; end if;
  c := cumul_reunir(nullif(avant->'cumul', 'null'), nullif(apres->'cumul', 'null'));
  if c is not null then r := r || jsonb_build_object('cumul', c); end if;
  if jsonb_typeof(qa) = 'object' then
    if jsonb_typeof(qb) is distinct from 'object' then r := r || jsonb_build_object('quete', qa);
    elsif jsonb_typeof(qa->'partie') = 'object'
      and coalesce((qa->'partie'->>'at')::numeric, 0) > coalesce((qb->'partie'->>'at')::numeric, 0) then
      r := jsonb_set(r, '{quete,partie}', qa->'partie');
    end if;
  end if;
  return r;
exception when others then return apres;            -- donnée inattendue : on n'empêche jamais d'enregistrer
end $$;

-- 50 × n × (n - 1) XP pour le niveau n, comme levelFromXp dans le jeu.
create or replace function niveau_xp(p_xp int) returns int language sql immutable as $$
  select greatest(1, floor((1 + sqrt(1 + greatest(0, coalesce(p_xp, 0)) / 12.5::float8)) / 2)::int)
$$;

create or replace function profil_ecrire(
  p_id uuid, p_pseudo text, p_xp int, p_games int, p_wins int, p_level int,
  p_badge text, p_data jsonb, p_updated_at timestamptz
) returns void language plpgsql security definer as $$
declare v_pseudo text := left(btrim(coalesce(p_pseudo, '')), 24); p profiles; v_data jsonb := p_data;
        v_xp int; v_plafond int; v_games int; v_wins int;
begin
  if p_id is null then return; end if;
  if exists (select 1 from comptes_retires where id = p_id) then raise exception 'code-change'; end if;
  -- un vrai profil pèse quelques dizaines de Ko
  if octet_length(p_data::text) > 1000000 then raise exception 'trop-gros'; end if;
  select * into p from profiles where id = p_id for update;
  if pseudo_cle(v_pseudo) <> '' and pseudo_cle(v_pseudo) is distinct from pseudo_cle(p.pseudo) then
    -- deux joueurs qui prennent le même pseudo au même instant : un seul l'aura
    perform pg_advisory_xact_lock(hashtext('pseudo:' || pseudo_cle(v_pseudo)));
    if pseudo_pris(v_pseudo, p_id) then v_pseudo := coalesce(p.pseudo, ''); end if;
  end if;

  if p.id is not null then v_data := profil_data_reunir(p.data, p_data); end if;
  v_xp    := greatest(0, coalesce(p_xp, 0), cumul_total(v_data->'cumul', 'xp'));
  v_games := greatest(0, coalesce(p_games, 0), cumul_total(v_data->'cumul', 'games'), coalesce(p.games, 0));
  v_wins  := greatest(0, coalesce(p_wins, 0), cumul_total(v_data->'cumul', 'wins'), coalesce(p.wins, 0));
  -- Plafond : 5 000 XP par jour écoulé depuis le dernier passage (30 jours au
  -- plus), 15 000 pour un profil neuf. Un gain légitime plus gros (long séjour
  -- hors ligne, comptes réunis) n'est pas perdu : le jeu le garde et le
  -- classement le rattrape de 5 000 par jour.
  if p.id is null then v_plafond := 15000;
  elsif p.xp_jour = current_date then v_plafond := coalesce(p.xp_plafond, 0);
  else v_plafond := coalesce(p.xp, 0) + 5000 * greatest(1, least(30, current_date - coalesce(p.xp_jour, p.updated_at::date, current_date)));
  end if;
  v_xp := greatest(coalesce(p.xp, 0), least(v_xp, v_plafond));

  insert into profiles as t (id, pseudo, xp, games, wins, level, badge, data, updated_at, xp_jour, xp_plafond)
  values (p_id, v_pseudo, v_xp, v_games, v_wins, niveau_xp(v_xp), left(p_badge, 16),
          v_data, least(coalesce(p_updated_at, now()), now()), current_date, v_plafond)
  on conflict (id) do update
    set pseudo = excluded.pseudo, badge = excluded.badge, data = excluded.data, updated_at = excluded.updated_at,
        xp = greatest(excluded.xp, t.xp), games = excluded.games, wins = excluded.wins, level = excluded.level,
        xp_jour = excluded.xp_jour, xp_plafond = excluded.xp_plafond;
  -- de temps en temps, le ménage des visites sans lendemain
  if random() < 0.005 then perform profils_vides_effacer(); end if;
end $$;

-- ---------- 4. Fusion annulable ----------
create or replace function comptes_fusionner(p_garde uuid, p_absorbe uuid)
returns text language plpgsql security definer as $$
declare g profiles; a profiles; v jsonb; v_jours jsonb;
begin
  if p_garde is null or p_absorbe is null or p_garde = p_absorbe then return 'meme'; end if;
  select * into g from profiles where id = p_garde for update;
  select * into a from profiles where id = p_absorbe for update;
  if g.id is null or a.id is null then return 'introuvable'; end if;
  -- un compte d'administrateur donnerait ses droits à l'autre appareil
  if is_admin(p_garde) or is_admin(p_absorbe) then return 'admin'; end if;

  -- photo d'avant : le profil absorbé, et tout ce qui va changer de main
  execute format('select coalesce(jsonb_agg(jsonb_build_array(x.game::text, x.day::text)), ''[]'') from daily_results x
                   where x.player_id::text = %L and not exists (select 1 from daily_results y
                     where y.player_id::text = %L and y.game = x.game and y.day = x.day)', a.id::text, g.id::text) into v_jours;
  v := jsonb_build_object('profil', to_jsonb(a) - 'pub', 'elo', g.elo, 'elo_games', g.elo_games, 'jours', v_jours,
    'defense',   (select to_jsonb(d) from defenses d where d.player_id = a.id),
    'defense_g', exists (select 1 from defenses where player_id = g.id),
    'def',       (select coalesce(jsonb_agg(id), '[]') from defense_attacks where defender_id = a.id),
    'att',       (select coalesce(jsonb_agg(id), '[]') from defense_attacks where attacker_id = a.id),
    'd1',        (select coalesce(jsonb_agg(id), '[]') from duels where p1_id = a.id),
    'd2',        (select coalesce(jsonb_agg(id), '[]') from duels where p2_id = a.id),
    'royale',    (select coalesce(jsonb_agg(x.room_id), '[]') from royale_players x where x.player_id = a.id
                   and not exists (select 1 from royale_players y where y.player_id = g.id and y.room_id = x.room_id)),
    'course',    (select coalesce(jsonb_agg(theme), '[]') from race_records where player_id = a.id),
    'memo',      (select to_jsonb(m) from memo_records m where m.player_id = a.id),
    'memo_g',    (select to_jsonb(m) from memo_records m where m.player_id = g.id),
    'traineau',  (select coalesce(jsonb_agg(to_jsonb(m)), '[]') from traineau_records m where m.player_id = a.id),
    'traineau_g',(select coalesce(jsonb_agg(to_jsonb(m)), '[]') from traineau_records m where m.player_id = g.id),
    'propos',    (select coalesce(jsonb_agg(id), '[]') from perso_suggestions where author_id = a.id),
    'codes',     (select coalesce(jsonb_agg(code), '[]') from codes_faciles where id = a.id));
  update compte_fusions set avant = null where avant is not null and at < now() - interval '30 days';

  insert into compte_fusions (absorbe, cible, xp, games, wins, data, avant)
  values (a.id, g.id, a.xp, a.games, a.wins, a.data, v)
  on conflict (absorbe) do update set cible = excluded.cible, xp = excluded.xp, games = excluded.games, wins = excluded.wins,
    data = excluded.data, avant = excluded.avant, prise = false, suivi = true, at = now();
  update compte_fusions set cible = g.id where cible = a.id;

  update profiles set
    pseudo = coalesce(nullif(btrim(g.pseudo), ''), a.pseudo),
    xp = greatest(g.xp, a.xp), games = greatest(g.games, a.games), wins = greatest(g.wins, a.wins),
    level = niveau_xp(greatest(g.xp, a.xp)), updated_at = greatest(g.updated_at, a.updated_at), xp_jour = null,
    elo = case when coalesce(a.elo_games, 0) > coalesce(g.elo_games, 0) then a.elo else g.elo end,
    elo_games = greatest(coalesce(g.elo_games, 0), coalesce(a.elo_games, 0))
   where id = g.id;

  -- résultats du jour : le compte gardé l'emporte s'il a joué le même jour
  execute format('delete from daily_results x where x.player_id::text = %L and exists
                   (select 1 from daily_results y where y.player_id::text = %L and y.game = x.game and y.day = x.day)', a.id::text, g.id::text);
  execute format('update daily_results set player_id = %L where player_id::text = %L', g.id, a.id::text);

  -- Défense : un seul mot par joueur
  if exists (select 1 from defenses where player_id = g.id) then
    delete from defense_attacks where defender_id = a.id;
    delete from defenses where player_id = a.id;
  else
    delete from defense_attacks where defender_id = a.id and attacker_id = g.id;
    update defenses set player_id = g.id where player_id = a.id;
    update defense_attacks set defender_id = g.id where defender_id = a.id;
  end if;
  delete from defense_attacks x where x.attacker_id = a.id and (x.defender_id = g.id or exists
    (select 1 from defense_attacks y where y.attacker_id = g.id and y.defender_id = x.defender_id and y.version = x.version));
  update defense_attacks set attacker_id = g.id where attacker_id = a.id;

  delete from duels where (p1_id = a.id and p2_id = g.id) or (p1_id = g.id and p2_id = a.id);
  update duels set p1_id = g.id where p1_id = a.id;
  update duels set p2_id = g.id where p2_id = a.id;

  delete from royale_players x where x.player_id = a.id
     and exists (select 1 from royale_players y where y.player_id = g.id and y.room_id = x.room_id);
  update royale_players set player_id = g.id where player_id = a.id;

  update race_records set player_id = g.id where player_id = a.id;
  -- records : le meilleur des deux (Mémorisation : le plus petit temps)
  delete from memo_records x using memo_records y where x.player_id in (a.id, g.id) and y.player_id in (a.id, g.id)
     and x.player_id <> y.player_id and (x.secondes > y.secondes or (x.secondes = y.secondes and x.player_id = a.id));
  update memo_records set player_id = g.id where player_id = a.id;
  delete from traineau_records x using traineau_records y where x.player_id in (a.id, g.id) and y.player_id in (a.id, g.id)
     and x.player_id <> y.player_id and x.saison = y.saison and (x.score < y.score or (x.score = y.score and x.player_id = a.id));
  update traineau_records set player_id = g.id where player_id = a.id;

  update perso_suggestions set author_id = g.id where author_id = a.id;
  update codes_faciles set id = g.id where id = a.id;      -- les deux codes notés ouvrent le compte gardé
  delete from compte_demandes where demandeur = a.id;
  delete from profiles where id = a.id;
  insert into comptes_retires (id) values (a.id) on conflict do nothing;
  return 'ok';
end $$;
revoke execute on function comptes_fusionner(uuid,uuid) from public, anon, authenticated;

-- Annuler : le compte absorbé renaît tel qu'il était. Le compte gardé garde
-- les badges et jetons déjà reçus (rien ne dit d'où vient un badge), mais rend
-- les résultats, duels et records qui n'étaient pas les siens.
create or replace function admin_fusion_annuler(p_admin uuid, p_pub uuid)
returns text language plpgsql security definer as $$
declare f compte_fusions; v jsonb; a uuid; g uuid; r record;
begin
  if not is_admin(p_admin) then return 'interdit'; end if;
  select * into f from compte_fusions where masque(absorbe) = p_pub for update;
  if f.absorbe is null then return 'introuvable'; end if;
  if f.avant is null or f.at < now() - interval '30 days' then return 'trop-tard'; end if;
  a := f.absorbe; g := f.cible; v := f.avant;
  if exists (select 1 from profiles where id = a) then return 'deja'; end if;
  delete from comptes_retires where id = a;
  insert into profiles (id, pseudo, xp, games, wins, level, badge, data, updated_at, elo, elo_games)
  select a, p.pseudo, p.xp, p.games, p.wins, p.level, p.badge, p.data, p.updated_at, p.elo, p.elo_games
    from jsonb_populate_record(null::profiles, v->'profil') p;

  for r in select x->>0 as game, x->>1 as day from jsonb_array_elements(v->'jours') x loop
    execute format('update daily_results set player_id = %L where player_id::text = %L and game::text = %L and day::text = %L', a, g::text, r.game, r.day);
  end loop;

  if jsonb_typeof(v->'defense') = 'object' then
    if not (v->>'defense_g')::boolean then
      update defenses set player_id = a where player_id = g and created_at = (v->'defense'->>'created_at')::timestamptz;
    end if;
    insert into defenses select * from jsonb_populate_record(null::defenses, v->'defense') on conflict do nothing;
  end if;
  update defense_attacks set defender_id = a where defender_id = g and v->'def' @> to_jsonb(id);
  update defense_attacks set attacker_id = a where attacker_id = g and v->'att' @> to_jsonb(id);
  update duels set p1_id = a where p1_id = g and v->'d1' @> to_jsonb(id);
  update duels set p2_id = a where p2_id = g and v->'d2' @> to_jsonb(id);
  update royale_players set player_id = a where player_id = g and v->'royale' @> to_jsonb(room_id);
  update race_records set player_id = a where player_id = g and v->'course' @> to_jsonb(theme);
  update perso_suggestions set author_id = a where author_id = g and v->'propos' @> to_jsonb(id);
  update codes_faciles set id = a where id = g and v->'codes' @> to_jsonb(code);

  -- records : chacun retrouve le sien ; celui battu depuis la fusion reste au compte gardé
  if jsonb_typeof(v->'memo') = 'object' then
    delete from memo_records where player_id = g and secondes = (v->'memo'->>'secondes')::int;
    insert into memo_records select * from jsonb_populate_record(null::memo_records, v->'memo') on conflict do nothing;
    if jsonb_typeof(v->'memo_g') = 'object' then
      insert into memo_records select (jsonb_populate_record(null::memo_records, (v->'memo_g') || jsonb_build_object('player_id', g))).* on conflict do nothing;
    end if;
  end if;
  delete from traineau_records t using jsonb_populate_recordset(null::traineau_records, v->'traineau') x
   where t.player_id = g and t.saison = x.saison and t.score = x.score;
  insert into traineau_records select * from jsonb_populate_recordset(null::traineau_records, v->'traineau') on conflict do nothing;
  insert into traineau_records (player_id, saison, pseudo, score, distance, at)
  select g, x.saison, x.pseudo, x.score, x.distance, x.at from jsonb_populate_recordset(null::traineau_records, v->'traineau_g') x on conflict do nothing;

  update profiles set elo = (v->>'elo')::int, elo_games = coalesce((v->>'elo_games')::int, 0)
   where id = g and elo_games = (v->'profil'->>'elo_games')::int and elo_games > coalesce((v->>'elo_games')::int, 0);
  delete from compte_fusions where absorbe = a;
  return 'ok';
end $$;

create or replace function admin_fusions(p_admin uuid)
returns table (pub uuid, pseudo text, xp int, games int, garde_pseudo text, garde_xp int, at timestamptz)
language plpgsql security definer stable as $$
begin
  if not is_admin(p_admin) then return; end if;
  return query select masque(f.absorbe), f.avant->'profil'->>'pseudo', f.xp, f.games, p.pseudo::text, p.xp::int, f.at
    from compte_fusions f join profiles p on p.id = f.cible
   where f.avant is not null and f.at > now() - interval '30 days' order by f.at desc limit 50;
end $$;

-- L'appareil passé sur un compte gardé garde son ancien code de côté :
-- si la fusion est annulée, il revient à son compte.
create or replace function compte_fusion_annulee(p_ancien uuid) returns boolean
language sql security definer stable as $$
  select exists (select 1 from profiles where id = p_ancien) and not exists (select 1 from comptes_retires where id = p_ancien);
$$;

-- ---------- 5. Supprimer son compte ----------
create or replace function compte_supprimer(p_id uuid) returns text
language plpgsql security definer as $$
declare v_code uuid;
begin
  if p_id is null or not exists (select 1 from profiles where id = p_id) then return 'introuvable'; end if;
  if is_admin(p_id) then return 'admin'; end if;
  execute format('delete from daily_results where player_id::text = %L', p_id::text);
  delete from defense_attacks where defender_id = p_id;
  delete from defenses where player_id = p_id;
  delete from memo_records where player_id = p_id;
  delete from traineau_records where player_id = p_id;
  delete from race_records where player_id = p_id;
  -- ce que d'autres joueurs ont encore sous les yeux reste, mais sans nom
  v_code := gen_random_uuid();
  update defense_attacks set attacker_id = v_code, attacker_pseudo = 'Joueur supprimé' where attacker_id = p_id;
  update duels set p1_id = v_code, p1_pseudo = 'Joueur supprimé', p1_badge = null where p1_id = p_id;
  update duels set p2_id = v_code, p2_pseudo = 'Joueur supprimé', p2_badge = null where p2_id = p_id;
  update royale_players set player_id = v_code, pseudo = 'Joueur supprimé', badge = null where player_id = p_id;
  update perso_suggestions set author_id = null, author_pseudo = null where author_id = p_id;
  delete from compte_demandes where demandeur = p_id or nouveau_code = p_id;
  delete from compte_fusions where cible = p_id or absorbe = p_id;
  delete from codes_faciles where id = p_id;
  delete from profiles where id = p_id;
  insert into comptes_retires (id, supprime) values (p_id, true) on conflict (id) do update set supprime = true;
  return 'ok';
end $$;
create or replace function compte_est_supprime(p_id uuid) returns boolean
language sql security definer stable as $$ select exists (select 1 from comptes_retires where id = p_id and supprime) $$;

-- Changer son code : les codes faciles déjà donnés ne marchent plus non plus.
create or replace function compte_nouveau_code(p_id uuid)
returns uuid language plpgsql security definer as $$
declare v_new uuid := gen_random_uuid(); v_cols text;
begin
  if p_id is null or not exists (select 1 from profiles where id = p_id) then raise exception 'introuvable'; end if;
  if exists (select 1 from comptes_retires where id = p_id) then raise exception 'code-change'; end if;
  -- le profil change de code ; si une autre table s'y rattache par une clé
  -- étrangère (base créée à la main), on passe par une copie
  begin
    update profiles set id = v_new where id = p_id;
  exception when foreign_key_violation then
    select string_agg(quote_ident(column_name), ', ' order by ordinal_position) into v_cols
      from information_schema.columns
     where table_schema = 'public' and table_name = 'profiles'
       and column_name <> 'id' and is_generated = 'NEVER';
    execute format('insert into profiles (id, %s) select %L, %s from profiles where id = %L', v_cols, v_new, v_cols, p_id);
  end;
  execute format('update daily_results set player_id = %L where player_id::text = %L', v_new, p_id::text);
  update defenses         set player_id   = v_new where player_id   = p_id;
  update defense_attacks  set defender_id = v_new where defender_id = p_id;
  update defense_attacks  set attacker_id = v_new where attacker_id = p_id;
  update duels            set p1_id = v_new where p1_id = p_id;
  update duels            set p2_id = v_new where p2_id = p_id;
  update royale_players   set player_id = v_new where player_id = p_id;
  update race_records     set player_id = v_new where player_id = p_id;
  update memo_records     set player_id = v_new where player_id = p_id;
  update traineau_records set player_id = v_new where player_id = p_id;
  update app_admins       set player_id = v_new where player_id = p_id;
  update perso_suggestions set author_id = v_new where author_id = p_id;
  delete from codes_faciles where id = p_id;
  update compte_fusions   set cible = v_new, suivi = false where cible = p_id;
  delete from profiles where id = p_id;
  insert into comptes_retires (id) values (p_id);
  return v_new;
end $$;

revoke execute on function profil_data_reunir(jsonb,jsonb) from public, anon, authenticated;
grant execute on function compte_code_facile(uuid)          to anon, authenticated;
grant execute on function compte_par_code(text)             to anon, authenticated;
grant execute on function compte_supprimer(uuid)            to anon, authenticated;
grant execute on function compte_est_supprime(uuid)         to anon, authenticated;
grant execute on function compte_fusion_annulee(uuid)       to anon, authenticated;
grant execute on function admin_fusions(uuid)               to anon, authenticated;
grant execute on function admin_fusion_annuler(uuid,uuid)   to anon, authenticated;
