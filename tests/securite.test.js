/* ===================================================================
   Sécurité des comptes (2.7.2) : le code d'un compte (son uuid) ne doit
   jamais sortir de la base pour un AUTRE joueur. On vérifie le schéma
   (masques, droits de lecture) et le client (aucune lecture directe de
   l'identifiant, masque calculé comme la base).
   =================================================================== */
"use strict";
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");

module.exports = async function ({ groupe, verifie, ok, egal, vide, RACINE }) {
  const lire = (f) => fs.readFileSync(path.join(RACINE, f), "utf8");
  const sql = lire("duel/schema.sql");
  const v212 = sql.slice(sql.indexOf("-- v2.12 — SÉCURITÉ DES COMPTES"));
  groupe("Sécurité des comptes");

  verifie("tables : l'identifiant et les données privées ne sont plus lisibles", () => {
    ok(v212.length > 1000, "section v2.12 absente");
    ok(/revoke all on profiles from anon, authenticated/.test(v212), "profiles encore lisible en entier");
    const gp = (v212.match(/grant select \(([^)]*)\)\s*on profiles/) || [])[1] || "";
    ok(gp && !/\bid\b/.test(gp) && !/\bdata\b/.test(gp), "profiles : id ou data encore lisibles (" + gp + ")");
    const gd = (v212.match(/grant select \(([^)]*)\) on daily_results/) || [])[1] || "";
    ok(gd && !/player_id/.test(gd), "daily_results : player_id encore lisible");
    const gr = (v212.match(/grant select \(([^)]*)\) on race_records/) || [])[1] || "";
    ok(gr && !/player_id/.test(gr), "race_records : player_id encore lisible");
    ["memo_records", "traineau_records", "royale_rooms", "royale_players"].forEach(t =>
      ok(new RegExp("revoke all on [^;]*\\b" + t + "\\b").test(v212), t + " encore lisible"));
  });

  verifie("fonctions : un autre joueur n'est désigné que par son masque", () => {
    // la DERNIÈRE définition de chaque fonction est celle qui compte
    const derniere = (nom) => { const i = sql.lastIndexOf("create or replace function " + nom + "("); return i < 0 ? "" : sql.slice(i, sql.indexOf("$$;", sql.indexOf("$$", i) + 2)); };
    ok(/masque\(p\.player_id\)/.test(derniere("royale_state")), "royale_state renvoie les codes des joueurs");
    ok(/select masque\(d\.player_id\)/.test(derniere("defense_targets")), "defense_targets renvoie les codes");
    ok(/select masque\(a\.defender_id\)/.test(derniere("defense_history")), "defense_history renvoie les codes");
    ["duel_create", "duel_join", "duel_get", "duel_report", "duel_emote", "duel_moves", "race_create", "race_join", "duel_quick", "race_quick"]
      .forEach(f => { const c = derniere(f); ok(c && !/return v_row;/.test(c) && /duel_masque\(v_row\)/.test(c), f + " renvoie la ligne sans masque"); });
    ["defense_attack", "defense_report", "defense_rate"].forEach(f =>
      ok(/defense_cible\(p_target\)/.test(derniere(f)), f + " n'accepte pas le masque de la cible"));
    ok(/revoke execute on function defense_cible\(uuid\) from public, anon, authenticated/.test(v212), "le résolveur de masque doit rester interne");
  });

  verifie("le client ne lit ni n'écrit plus les tables par l'identifiant", () => {
    const prof = lire("profiles/profile.js"), duel = lire("duel/duel.js"), idx = lire("index.html");
    // seules exceptions : les replis pour une base pas encore mise à jour (où
    // l'identifiant était lisible de toute façon ; une base à jour les refuse)
    const horsReplis = [prof, duel, idx].join("\n").split("\n")
      .filter(l => !/getAncien\(|base pas à jour/.test(l)).join("\n");
    vide(horsReplis.match(/select=[^"&]*\bid\b/g) || [], "requête select=id");
    vide(horsReplis.match(/player_id=eq\./g) || [], "filtre player_id=eq.");
    // écriture : par les fonctions de la base ; l'écriture directe n'existe
    // plus que comme repli quand la fonction est absente (base pas à jour)
    ok(/rpcP\("profil_ecrire", donnees\)/.test(prof) && /if \(absente\(e\)\) pushAncien\(/.test(prof), "écriture directe du profil");
    ok((prof.match(/rest\/v1\/profiles", \{/g) || []).length === 1, "une seule écriture directe du profil (le repli)");
    ok(/if \(!absente\(e\)\) return false;\s*return fetch\(API \+ "\/rest\/v1\/daily_results\?on_conflict/.test(prof), "écriture directe des résultats du jour hors repli");
    ok(/id === m\.pub/.test(duel) && /pub: \(window\.Profile && window\.Profile\.masque\)/.test(duel), "le client ne se reconnaît pas par son masque");
  });

  verifie("schema.sql se rejoue en entier : chaque changement de type de retour est précédé d'un drop", () => {
    // PostgreSQL refuse « create or replace » si le type de retour change ;
    // rejouer tout le fichier recrée d'abord les ANCIENNES versions, donc
    // chaque définition d'une fonction dont le retour varie doit avoir son drop.
    const re = /create or replace function\s+(\w+)\s*\(([\s\S]*?)\)\s*returns\s+(table\s*\([\s\S]*?\)|setof \w+|\S+)/gi;
    const defs = []; let m;
    while ((m = re.exec(sql))) {
      const types = m[2].split(",").map(a => a.replace(/\bdefault\b.*/i, "").trim().split(/\s+/)[1] || "").join(",");
      defs.push({ nom: m[1], types, ret: m[3].replace(/\s+/g, " ").toLowerCase(), pos: m.index });
    }
    const manque = [];
    defs.forEach(d => {
      const autres = defs.filter(x => x.nom === d.nom && x.types === d.types);
      if (new Set(autres.map(x => x.ret)).size < 2) return;
      const avant = sql.slice(Math.max(0, d.pos - 400), d.pos);
      if (!new RegExp("drop function if exists " + d.nom + "\\(").test(avant))
        manque.push(d.nom + " (ligne " + (sql.slice(0, d.pos).split("\n").length) + ")");
    });
    vide(manque, "drop manquant avant");
  });

  verifie("fichiers déployés avant le SQL : rien ne casse (régression 2.7.2)", () => {
    const duel = lire("duel/duel.js"), prof = lire("profiles/profile.js"), idx = lire("index.html");
    // se reconnaître : par le masque (base à jour) OU par le code (base pas à jour)
    ok(/function soiMeme\(id, m\) \{ return !!id && \(id === m\.pub \|\| String\(id\)\.toLowerCase\(\) === m\.id\); \}/.test(duel), "soiMeme");
    ok(/moi: soiMeme\(x\.player_id, m\)/.test(duel), "Battle Royale : se reconnaître des deux façons");
    ok((duel.match(/soiMeme\(d\.p1_id, m\)/g) || []).length === 2, "Duel et Course : se reconnaître des deux façons");
    ok(/rpc\("royale_start", \{ p_code: code \}\)/.test(duel.slice(duel.indexOf("lobby: function"))), "sans vote côté base, « Lancer » doit lancer");
    // profil : sans les fonctions v2.12, retour aux anciennes requêtes
    ok(/e\.absente = r\.status === 404/.test(prof), "fonction absente non détectée");
    ["pushAncien(", "getAncien(\"profiles?select=*&id=eq.", "daily_results?on_conflict=player_id,game,day"].forEach(x =>
      ok(prof.includes(x.replace(/\\/g, "")), "repli manquant : " + x));
    // la salle d'attente ne met pas dehors sur une seule lecture
    ok(/else if\(royAbsences >= 6\) royHorsSalle\("Tu n'es plus dans cette salle\."\)/.test(idx), "sortie de salle trop rapide");
  });

  verifie("demandes de récupération de compte (2.7.6) : le nouveau code ne va qu'au demandeur", () => {
    const v214 = sql.slice(sql.indexOf("-- v2.14 — Demandes de récupération de compte"));
    ok(v214.length > 500, "section v2.14 absente");
    ok(/alter table compte_demandes enable row level security;\s*revoke all on compte_demandes from anon, authenticated;/.test(v214), "table des demandes lisible");
    ok(/case when d\.statut = 'accepte' then d\.nouveau_code end\s+from compte_demandes d\s+where d\.demandeur = p_id/.test(v214), "le code doit n'aller qu'au demandeur");
    ok(/create or replace function admin_demande_traiter[\s\S]*?if not is_admin\(p_admin\) then return 'interdit'/.test(v214), "rendre un compte : réservé aux administrateurs");
    ok(/v_new := compte_nouveau_code\(v_cible\)/.test(v214), "le compte rendu doit changer de code");
    const prof = lire("profiles/profile.js");
    ok(/id="demandeOuvrir"/.test(prof) && /rpcP\("compte_demander"/.test(prof) && /basculerVers\(r\.code\)/.test(prof), "formulaire et retour automatique du compte");
  });

  verifie("profil ancien sans eloGames : ses compteurs sont quand même complétés", () => {
    const prof = lire("profiles/profile.js");
    ok(/if \(!state\.b\) state\.b = freshCounters\(\);\s*else \{ var f = freshCounters\(\);/.test(prof), "le « else » des compteurs doit suivre directement le test de state.b");
  });

  verifie("paramètres : raccourci sur l'écran d'accueil, sans toucher au thème", () => {
    const idx = lire("index.html");
    ok(/id="installBtn"/.test(idx) && /addEventListener\("beforeinstallprompt"/.test(idx), "bouton d'installation");
    ok(/Sur l'écran d'accueil/.test(idx), "consigne iPhone");
    ok(/querySelectorAll\("\.perso-th\[data-th\]"\)/.test(idx), "seuls les boutons de thème changent le thème");
  });

  verifie("le masque calculé par le jeu est celui de la base", () => {
    const src = lire("profiles/profile.js");
    const debut = src.indexOf("  function md5hex(str) {"), fin = src.indexOf("  function todayStr()");
    const f = new Function(src.slice(debut, fin) + "; return { md5hex, masqueDe };")();
    ["", "abc", "x".repeat(55), "y".repeat(56), "z".repeat(119)].forEach(t =>
      egal(f.md5hex(t), crypto.createHash("md5").update(t).digest("hex"), "md5 faux (" + t.length + " car.)"));
    const id = "11111111-1111-4111-8111-111111111111";
    const h = crypto.createHash("md5").update("mes-public:" + id).digest("hex");
    egal(f.masqueDe(id.toUpperCase()), [h.slice(0, 8), h.slice(8, 12), h.slice(12, 16), h.slice(16, 20), h.slice(20)].join("-"));
    ok(/md5\('mes-public:' \|\| p::text\)::uuid/.test(v212), "la base n'utilise plus le même masque");
  });

  verifie("doublons (2.9.0) : fusion réservée à l'administrateur, pseudo pris refusé partout", () => {
    const v215 = sql.slice(sql.indexOf("-- v2.15 — DOUBLONS")), prof = lire("profiles/profile.js"), idx = lire("index.html");
    ok(v215.length > 3000 && sql.lastIndexOf("function profil_ecrire(") > sql.indexOf("-- v2.15"), "section v2.15 absente ou écrasée");
    ["comptes_fusionner\\(uuid,uuid\\)", "pseudo_pris\\(text,uuid\\)"].forEach(f =>
      ok(new RegExp("revoke execute on function " + f + " from public, anon, authenticated").test(v215), f + " doit rester interne"));
    ["admin_doublons", "admin_fusionner", "admin_doublon_ignorer"].forEach(f => {
      const c = v215.slice(v215.indexOf("create or replace function " + f + "("));
      ok(/^[\s\S]{0,500}?if not is_admin\(p_admin\) then return/.test(c), f + " ne vérifie pas l'administrateur");
    });
    const liste = v215.slice(v215.indexOf("function admin_doublons("), v215.indexOf("function admin_fusionner("));
    ok(!/select t\.k, t\.id/.test(liste) && /t\.pub, t\.pseudo/.test(liste), "la liste ne doit donner que le masque des comptes");
    ok(/if is_admin\(p_garde\) or is_admin\(p_absorbe\) then return 'admin'/.test(v215), "un compte administrateur ne doit jamais être fusionné");
    ok(/if pseudo_pris\(v_pseudo, p_id\) then v_pseudo/.test(v215), "la base doit refuser un pseudo pris même si le jeu ne demande pas");
    ok(!/function \(\) \{ setPseudo\(el\(/.test(prof), "le bouton OK doit passer par changerPseudo");
    ok(/if \(ok === true\) rpcP\("compte_fusions_fin"/.test(prof), "la fusion ne doit être close qu'une fois enregistrée");
    ok(/id="adminGoDoublons"/.test(idx) && /base à mettre à jour/.test(idx), "écran Doublons absent");
  });

  verifie("audit des comptes (2.9.1) : pas d'écriture à l'aveugle, fonctions internes fermées", () => {
    const v216 = sql.slice(sql.indexOf("-- v2.16 — AUDIT DES COMPTES")), prof = lire("profiles/profile.js");
    ok(v216.length > 2000 && sql.lastIndexOf("function profil_ecrire(") > sql.indexOf("-- v2.16"), "section v2.16 absente ou écrasée");
    ["discord_annoncer(text)", "discord_partie_duel()", "discord_partie_royale()", "duel_gc()", "is_admin(uuid)"].forEach(f =>
      ok(v216.replace(/ +/g, " ").includes("revoke execute on function " + f + " from public, anon, authenticated"), f + " encore appelable par tous"));
    ok(/v_xp := greatest\(coalesce\(p\.xp, 0\), least\(v_xp, v_plafond\)\)/.test(sql.slice(sql.lastIndexOf("function profil_ecrire("))), "l'XP d'un compte pourrait baisser");
    ok(/if \(luPour !== state\.id\) \{ syncNow\(\); return; \}/.test(prof), "le profil peut partir sans avoir été relu");
    ok(/return "erreur";/.test(prof) && /rem === "erreur"\) \{ syncing = false/.test(prof), "une panne de lecture passerait pour un compte vide");
    ok(/addEventListener\("storage"/.test(prof), "deux onglets s'écraseraient");
    ok(/store\.get\("motus\.compteId"/.test(prof), "le code du compte n'est pas gardé à part");
  });

  verifie("comptes (2.10.0) : codes faciles, suppression, plafond d'XP, fusion annulable", () => {
    const v217 = sql.slice(sql.indexOf("-- v2.17 — COMPTES")), prof = lire("profiles/profile.js");
    const mots = (v217.match(/string_to_array\('([A-Z ]+)', ' '\)/) || [])[1].split(" ");
    egal(mots.length, 256, "un octet tiré au sort doit toujours désigner un mot");
    egal(new Set(mots).size, 256, "un mot en double");
    vide(mots.filter(m => !/^[A-Z]{3,9}$/.test(m)), "mot difficile à noter");
    ok(/>= 600 then raise exception 'trop-essais'/.test(v217), "les essais de codes doivent être limités");
    ["code_nouveau\\(\\)", "comptes_fusionner\\(uuid,uuid\\)"].forEach(f => ok(new RegExp("revoke execute on function " + f + " from public, anon, authenticated").test(v217), f + " doit rester interne"));
    ["admin_fusions", "admin_fusion_annuler"].forEach(f => { const c = v217.slice(v217.indexOf("function " + f + "(")); ok(/^[\s\S]{0,420}?if not is_admin\(p_admin\) then return/.test(c), f + " ne vérifie pas l'administrateur"); });
    // tout ce qui porte l'identifiant d'un joueur doit être traité à la suppression
    const suppr = v217.slice(v217.indexOf("function compte_supprimer("), v217.indexOf("function compte_est_supprime("));
    ["daily_results", "defenses", "defense_attacks", "memo_records", "traineau_records", "race_records", "duels", "royale_players",
     "perso_suggestions", "compte_demandes", "compte_fusions", "codes_faciles", "profiles"].forEach(t => ok(suppr.includes(t), t + " oublié à la suppression"));
    ok(/delete from codes_faciles where id = p_id/.test(v217.slice(v217.lastIndexOf("function compte_nouveau_code("))), "changer de code doit couper l'ancien code facile");
    ok(/id="compteSupprimer"/.test(prof) && /id="supprimer"/.test(lire("confidentialite.html")), "suppression absente du jeu ou de la page de confidentialité");
  });

  verifie("XP par appareil (2.10.0) : deux appareils s'additionnent, rien n'est compté deux fois", () => {
    const js = lire("profiles/profile.js"), a = js.indexOf('  var CUMULS = ["xp"'), b = js.indexOf("  /* ---------- Motus Quête ----------");
    ok(a > 0 && b > a, "bloc introuvable");
    const appareil = (nom, xp) => new Function("state", "store", "levelFromXp", js.slice(a, b) +
      "return { state, fusionCumul, verserAutre, reporterGains, creerCumul };")({ xp, games: 0, wins: 0 }, { get: () => nom, set() {} }, () => 1);
    const vue = (p) => ({ xp: p.state.xp, games: 0, wins: 0, data: { cumul: JSON.parse(JSON.stringify(p.state.cumul)) } });
    const A = appareil("a", 1000), B = appareil("b", 1000);
    A.creerCumul(); B.fusionCumul(vue(A));
    A.state.xp += 200; B.state.xp += 300; A.reporterGains(); B.reporterGains();
    const va = vue(A), vb = vue(B); A.fusionCumul(vb); B.fusionCumul(va);
    egal(A.state.xp, 1500); egal(B.state.xp, 1500);
    for (let i = 0; i < 3; i++) { A.fusionCumul(vue(B)); B.fusionCumul(vue(A)); }
    egal(A.state.xp, 1500, "une synchronisation répétée ne doit rien ajouter");
    const C = appareil("c", 1520); C.fusionCumul(vue(A)); egal(C.state.xp, 1520, "appareil sans registre : seul le surplus compte");
    A.fusionCumul({ xp: 1600, games: 0, wins: 0, data: {} }); egal(A.state.xp, 1600, "écrit par une ancienne version");
    A.verserAutre({ xp: 700, games: 0, wins: 0 }); egal(A.state.xp, 1600, "un autre compte ne s'additionne pas");
  });
};
