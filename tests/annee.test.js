/* ===================================================================
   « Bonne année » : grilles de janvier, lettres, branchements.
   =================================================================== */
"use strict";
const fs = require("fs");
const path = require("path");

module.exports = async function ({ groupe, verifie, ok, egal, vide, RACINE }) {
  const lire = (f) => fs.readFileSync(path.join(RACINE, f), "utf8");
  const w0 = {}; new Function("window", lire("dico/motus-annee.js"))(w0);
  const A = w0.MOTUS_ANNEE;
  const mots = (g) => g.m.split(" ").map(s => { const p = s.split(","); return { mot: p[0], x: +p[1], y: +p[2], v: +p[3] }; });
  const contient = (base, m) => { const l = base.split(""); return m.split("").every(c => { const i = l.indexOf(c); if (i < 0) return false; l.splice(i, 1); return true; }); };

  groupe("« Bonne année »");

  verifie("31 grilles et 12 vœux, du 1er au 31 janvier", () => {
    egal(A.grilles.length, 31); egal(A.mois.length, 12); egal(A.debut.slice(4), "-01-01"); egal(A.fin.slice(4), "-01-31");
    egal(new Set(A.grilles.map(g => g.b)).size, 31, "deux jours avec les mêmes lettres");
    vide(A.mois.filter(m => /;/.test(m.v)), "point-virgule dans un vœu");
  });

  verifie("chaque mot se forme avec les lettres du cadran, et existe", () => {
    const D = {}; for (let l = 4; l <= 7; l++) D[l] = new Set(lire("dico/dico-0" + l + ".txt").split("\n"));
    const faux = [];
    A.grilles.forEach((g, i) => {
      const l = mots(g).map(m => m.mot), x = g.x.split(" ");
      if (!l.includes(g.b)) faux.push((i + 1) + ":" + g.b + " absent");
      l.concat(x).forEach(m => { if (!contient(g.b, m)) faux.push((i + 1) + ":" + m); if (m.length > 3 && !D[m.length].has(m)) faux.push((i + 1) + ":" + m + " inconnu"); });
      x.forEach(m => { if (l.includes(m)) faux.push((i + 1) + ":" + m + " en double"); });
      if (new Set(l).size !== l.length) faux.push((i + 1) + " mot en double");
      if (x.length < 15) faux.push((i + 1) + " trop peu de mots bonus");
    });
    vide(faux, "grilles fautives");
  });

  verifie("les croisements sont justes et aucun mot parasite n'apparaît", () => {
    const faux = [];
    A.grilles.forEach((g, i) => {
      const c = {}, voulus = new Set();
      mots(g).forEach(m => { voulus.add(m.mot + m.x + m.y + m.v); m.mot.split("").forEach((ch, k) => {
        const x = m.x + (m.v ? 0 : k), y = m.y + (m.v ? k : 0), cle = x + "," + y;
        if (x >= g.w || y >= g.h || x < 0 || y < 0) faux.push((i + 1) + " déborde"); if (c[cle] && c[cle] !== ch) faux.push((i + 1) + " croisement"); c[cle] = ch; }); });
      for (const v of [0, 1]) for (let y = 0; y < g.h; y++) for (let x = 0; x < g.w; x++) {
        const lit = (k) => c[(x + (v ? 0 : k)) + "," + (y + (v ? k : 0))];
        if (!lit(0) || lit(-1)) continue; let s = "", k = 0; while (lit(k)) s += lit(k++);
        if (s.length > 1 && !voulus.has(s + x + y + v)) faux.push((i + 1) + ":" + s);
      }
    });
    vide(faux, "grilles fautives");
  });

  verifie("actif du 1er au 31 janvier seulement", () => {
    const actif = (q) => { const w = { MOTUS_ANNEE: A }; new Function("window", "document", "localStorage", "Date", lire("nouvelan/annee.js"))(w, {}, { getItem: () => null, setItem() {} }, function () { return new Date(q); }); return w.BonneAnnee.actif(); };
    egal([actif("2026-12-31T23:59:59"), actif("2027-01-01T00:00:00"), actif("2027-01-31T23:59:59"), actif("2027-02-01T00:00:00")].join(), "false,true,true,false");
  });

  verifie("le mode est branché : clavier, sortie, menu, hors ligne, compte, classement", () => {
    const idx = lire("index.html"), sw = lire("sw.js"), pr = lire("profiles/profile.js");
    ok(/if\(mode==="annee"\)\{ if\(window\.BonneAnnee\) BonneAnnee\.touche\(a\); return; \}/.test(idx), "clavier physique");
    egal((idx.match(/if\(m!=="annee" && window\.BonneAnnee\) BonneAnnee\.arreter\(\)/g) || []).length, 2, "changer de mode n'arrête pas le jeu");
    ok(idx.indexOf("dico/motus-annee.js") < idx.indexOf("nouvelan/annee.js") && idx.indexOf("nouvelan/annee.js") < idx.indexOf("nouvelan/nouvelan.js"), "ordre de chargement");
    ["dico/motus-annee.js", "nouvelan/annee.js"].forEach(f => ok(sw.includes('"./' + f + '?v="'), f + " absent du cache"));
    ok(/annee: store\.get\("motus\.annee"/.test(pr) && /fusionAnnee\(rem\.data/.test(pr), "les grilles faites ne suivent pas le compte");
    ok(/data-td="annee"/.test(pr) && /annee: \{ art:/.test(pr), "pas de classement du jour");
  });
};
