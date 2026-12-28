/* ===================================================================
   Bonne année : dates, cadeau du 1er janvier, mode Feu d'artifice.
   =================================================================== */
"use strict";
const fs = require("fs");
const path = require("path");

module.exports = async function ({ groupe, verifie, ok, egal, vide, RACINE }) {
  const lire = (f) => fs.readFileSync(path.join(RACINE, f), "utf8");
  const w0 = {};
  new Function("window", lire("dico/motus-nouvelan.js"))(w0);
  const N = w0.MOTUS_NOUVELAN;

  /* nouvelan.js et feux.js à une date donnée, avec un vrai registre de jetons */
  function charger(quand, dejaJetons) {
    const Horloge = function () { return new Date(quand); };
    const set = {}, d = { getElementById: () => null, querySelector: () => null, addEventListener() {}, hidden: false };
    const memoire = { "motus.anCiel": "false" }, ls = { getItem: k => (k in memoire ? memoire[k] : null), setItem: (k, v) => { memoire[k] = String(v); } };
    let solde = dejaJetons || 0;
    const w = { MOTUS_NOUVELAN: N, localStorage: ls, MotusPont: {
      jetonsRecus: (cle, n) => { let r = 0; for (let i = 1; i <= n; i++) if (set["cadeau:" + cle + ":" + i]) r++; return r; },
      jetonsCadeau: (cle, n) => { let g = 0; for (let i = 1; i <= n; i++) { const id = "cadeau:" + cle + ":" + i; if (!set[id] && solde < 255) { set[id] = 1; solde++; g++; } } return g; } } };
    ["nouvelan/feux.js", "nouvelan/nouvelan.js"].forEach(f =>
      new Function("window", "document", "localStorage", "Date", lire(f))(w, d, ls, Horloge));
    w.solde = () => solde; w.depenser = (n) => { solde -= n; };
    return w;
  }

  groupe("Bonne année");

  verifie("endormi le 31 décembre à 23 h 59, allumé à minuit, éteint le 7 janvier", () => {
    const etat = (q) => { const w = charger(q); return [w.NouvelAn.actif(), w.Feux.actif()].join(); };
    egal(etat("2026-12-31T23:59:59"), "false,false");
    egal(etat("2027-01-01T00:00:00"), "true,true");
    egal(etat("2027-01-06T23:59:59"), "true,true");
    egal(etat("2027-01-07T00:00:00"), "false,false");
    const w = {}; new Function("window", lire("dico/motus-noel.js"))(w);
    ok(N.debut >= w.MOTUS_NOEL.debut && N.fin <= w.MOTUS_NOEL.fin, "l'événement doit se superposer à Noël");
  });

  verifie("cadeau : 50 jetons, le 1er janvier seulement, une seule fois", () => {
    egal(N.cadeau.jetons, 50);
    egal(charger("2026-12-31T23:59:59").NouvelAn.recuperer(), 0, "avant minuit");
    egal(charger("2027-01-02T00:00:00").NouvelAn.recuperer(), 0, "le lendemain");
    const w = charger("2027-01-01T09:00:00");
    egal(w.NouvelAn.etatCadeau(), "attend");
    egal(w.NouvelAn.recuperer(), 50); egal(w.NouvelAn.recuperer(), 0, "deuxième clic");
    egal(w.solde(), 50); egal(w.NouvelAn.etatCadeau(), "recu");
  });

  verifie("cadeau avec une réserve presque pleine : le reste attend jusqu'à minuit", () => {
    const w = charger("2027-01-01T09:00:00", 235);
    egal(w.NouvelAn.recuperer(), 20); egal(w.NouvelAn.etatCadeau(), "attend");
    w.depenser(40);
    egal(w.NouvelAn.recuperer(), 30); egal(w.NouvelAn.etatCadeau(), "recu");
  });

  verifie("mots des fusées : tapables, sans doublon, dans le dictionnaire", () => {
    const m = N.feux.mots;
    vide(m.filter(x => !/^[A-Z]{3,8}$/.test(x)), "mots non tapables");
    egal(new Set(m).size, m.length, "un mot en double");
    for (let l = 3; l <= 8; l++) ok(m.filter(x => x.length === l).length >= 8, "trop peu de mots de " + l + " lettres");
    const dico = (n) => lire("dico/dico-" + String(n).padStart(2, "0") + ".txt").split("\n");
    vide(m.filter(x => x.length >= 4 && !dico(x.length).includes(x)), "mots inconnus du jeu");
    ok(new Set(m.map(x => x[0])).size >= 12, "trop peu d'initiales : deux fusées ne commencent jamais pareil");
  });

  verifie("lettres brûlées : un seul mot possible à chaque fois", () => {
    const b = N.feux.brulees; ok(Object.keys(b).length >= 20);
    const faux = [];
    Object.keys(b).forEach(m => {
      const D = lire("dico/dico-" + String(m.length).padStart(2, "0") + ".txt").split("\n");
      b[m].forEach(k => { if (k < 1 || D.filter(d => d.slice(0, k) === m.slice(0, k) && d.slice(k + 1) === m.slice(k + 1)).length !== 1) faux.push(m + ":" + k); });
    });
    vide(faux, "lettre cachée ambiguë");
  });

  verifie("le mode est branché : clavier, sortie, menu, hors ligne, classement, Discord", () => {
    const idx = lire("index.html"), sw = lire("sw.js"), pr = lire("profiles/profile.js");
    ok(/if\(mode==="feux"\)\{ if\(window\.Feux\) Feux\.touche\(a\); return; \}/.test(idx), "les lettres n'arrivent pas au jeu");
    egal((idx.match(/if\(m!=="feux" && window\.Feux\) Feux\.arreter\(\)/g) || []).length, 2, "changer de mode n'arrête pas le spectacle");
    ok(/data-mode="feux"/.test(idx) && /id="anSection" style="display:none"/.test(idx), "la rubrique doit exister, cachée par défaut");
    ["dico/motus-nouvelan.js", "nouvelan/feux.js", "nouvelan/nouvelan.js"].forEach(f => ok(sw.includes('"./' + f + '?v="'), f + " absent du cache"));
    ok(idx.indexOf('src="./dico/motus-nouvelan.js') < idx.indexOf('src="./nouvelan/feux.js'), "les données doivent précéder le jeu");
    ok(idx.indexOf('src="./nouvelan/feux.js') < idx.indexOf('src="./nouvelan/nouvelan.js'), "le moteur des explosions doit précéder le cadeau");
    ok(/feux: \{ art:/.test(pr) && /data-td="feux"/.test(pr), "pas de classement du jour");
    ok(/\.\.\.bonneAnnee\(maintenant\)/.test(lire("scripts/discord.js")), "pas d'annonce Discord");
  });
};
