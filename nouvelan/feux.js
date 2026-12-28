/* Mot en Six — Feu d'artifice (Bonne année)
 *
 * Des fusées montent au-dessus de la ville, chacune porte un mot : on le tape
 * pour la faire exploser. Plus elle est haute, plus elle rapporte (×1, ×2,
 * puis ×3 dans la bande dorée) — attendre est donc un pari, car une fusée qui
 * atteint le sommet sans exploser fait pschitt.
 *
 * Règles :
 *  - pas de vies, mais l'AMBIANCE du public : elle baisse sans arrêt, de plus
 *    en plus vite. Chaque explosion la remonte, chaque fusée ratée la fait
 *    chuter. À zéro, le public rentre et le spectacle s'arrête ;
 *  - la série (explosions sans faute de frappe ni fusée ratée) multiplie les
 *    points, et toutes les 10 explosions le BOUQUET fait tout exploser ;
 *  - six tableaux, un toutes les 25 secondes : fusées doubles, mots à la
 *    lettre brûlée, vent, fusées d'or… et le rythme ne cesse de monter.
 *
 * Deux sortes de spectacles : celui du jour (un par jour : XP, jeton d'indice,
 * classement du jour, badges) et la répétition (illimitée, ne compte pas).
 *
 * Le moteur des explosions (Feux.moteur) sert aussi aux feux en fond et au
 * cadeau du 1er janvier : voir nouvelan/nouvelan.js.
 * Données : dico/motus-nouvelan.js.
 */
(function () {
  "use strict";
  var N = window.MOTUS_NOUVELAN;
  if (!N || !N.feux) return;
  var C = N.feux;
  var P = function () { return window.MotusPont || {}; };
  // moins d'animations demandées : peu de particules, aucun éclair
  var CALME = !!(window.matchMedia && matchMedia("(prefers-reduced-motion: reduce)").matches);

  /* =====================================================================
     LE MOTEUR : des particules qui laissent une traînée
     ===================================================================== */
  var TEINTES = [["#ff5a6e", "#ffd0a0"], ["#ffcf4a", "#fff3c4"], ["#5cc8ff", "#e2f6ff"], ["#7dff9b", "#eaffd8"],
                 ["#c58bff", "#ffd6fb"], ["#ff8a3c", "#ffe7a8"], ["#ff7ad1", "#ffe3f4"]];
  var FORMES = ["boule", "anneau", "etoile", "coeur", "palmier", "saule"];
  var FREIN = 2.1;                               // les étincelles partent vite et s'arrêtent en l'air
  function choix(l) { return l[Math.floor(Math.random() * l.length)]; }
  function moteur() {
    var g = [], files = [];
    function part(x, y, dx, dy, duree, coul, poids, taille) {
      if (g.length > 1500) return;
      duree *= 1.35;
      g.push({ x: x, y: y, px: x, py: y, vx: dx * FREIN, vy: dy * FREIN, v: duree, d: duree, c: coul, p: poids, t: taille || 2.2 });
    }
    /* r : rayon final, en pixels */
    function exploser(x, y, r, forme, teinte) {
      var c = teinte || choix(TEINTES), n = CALME ? 18 : Math.round(44 + r * 0.6), i, a, q;
      forme = forme || choix(FORMES);
      if (forme === "anneau") {
        for (i = 0; i < n; i++) { a = i / n * 6.283; part(x, y, Math.cos(a) * r, Math.sin(a) * r * 0.45, 1.3, c[0], 14); }
        for (i = 0; i < n / 2; i++) { a = Math.random() * 6.283; q = r * 0.4 * Math.random(); part(x, y, Math.cos(a) * q, Math.sin(a) * q, 1.1, c[1], 14); }
      } else if (forme === "etoile") {
        for (i = 0; i < n * 1.2; i++) {
          a = i / (n * 1.2) * 5; var k = Math.floor(a), f = a - k, p1 = pointe(k), p2 = pointe(k + 1);
          part(x, y, (p1[0] + (p2[0] - p1[0]) * f) * r, (p1[1] + (p2[1] - p1[1]) * f) * r, 1.4, i % 3 ? c[0] : c[1], 12);
        }
      } else if (forme === "coeur") {
        for (i = 0; i < n; i++) {
          a = i / n * 6.283;
          part(x, y, 16 * Math.pow(Math.sin(a), 3) / 17 * r, -(13 * Math.cos(a) - 5 * Math.cos(2 * a) - 2 * Math.cos(3 * a) - Math.cos(4 * a)) / 17 * r, 1.5, i % 4 ? "#ff5a7e" : "#ffd0dc", 10);
        }
      } else if (forme === "palmier" || forme === "saule") {
        var br = forme === "palmier" ? 9 : 22;
        for (i = 0; i < br; i++) {
          a = i / br * 6.283 + Math.random() * 0.2;
          for (q = 0.45; q <= 1; q += forme === "palmier" ? 0.08 : 0.2)
            part(x, y, Math.cos(a) * r * q, Math.sin(a) * r * q * 0.9 - r * 0.15, forme === "saule" ? 2.3 : 1.6, forme === "saule" ? "#ffd27a" : c[0], forme === "saule" ? 52 : 38, 1.9);
        }
      } else {
        for (i = 0; i < n * 1.5; i++) {
          a = Math.random() * 6.283; var z = Math.random() * 2 - 1, s = Math.sqrt(1 - z * z), interieur = i % 3 === 0;
          part(x, y, Math.cos(a) * s * r * (interieur ? 0.5 : 1), Math.sin(a) * s * r * (interieur ? 0.5 : 1), 1.1 + Math.random() * 0.6, interieur ? c[1] : c[0], 20);
        }
      }
      return c;
    }
    function pointe(k) { var a = -Math.PI / 2 + k * 4 * Math.PI / 5; return [Math.cos(a), Math.sin(a)]; }
    /* un mot écrit en étincelles (« 2027 ») */
    function ecrire(txt, x, y, largeur) {
      var h = 40, cv = document.createElement("canvas"), c = cv.getContext("2d");
      c.font = "900 " + h + "px system-ui,sans-serif"; var w = Math.ceil(c.measureText(txt).width);
      cv.width = w; cv.height = h; c.font = "900 " + h + "px system-ui,sans-serif"; c.textBaseline = "middle"; c.fillText(txt, 0, h / 2 + 2);
      var d = c.getImageData(0, 0, w, h).data, e = largeur / w, pas = CALME ? 5 : 3;
      for (var j = 0; j < h; j += pas) for (var i = 0; i < w; i += pas)
        if (d[(j * w + i) * 4 + 3] > 128) part(x, y, (i - w / 2) * e, (j - h / 2) * e, 2 + Math.random() * 0.5, Math.random() < 0.3 ? "#fff" : "#ffcf4a", 5, 1.8);
    }
    return {
      exploser: exploser, ecrire: ecrire,
      etincelle: function (x, y, c) { part(x, y, (Math.random() - 0.5) * 8, 6 + Math.random() * 12, 0.35 + Math.random() * 0.25, c || "#ffd27a", 30, 1.3); },
      plusTard: function (s, fn) { files.push({ s: s, f: fn }); },
      get nombre() { return g.length + files.length; },
      vider: function () { g = []; files = []; },
      avancer: function (dt) {
        for (var k = files.length - 1; k >= 0; k--) { files[k].s -= dt; if (files[k].s <= 0) files.splice(k, 1)[0].f(); }
        var fr = Math.exp(-FREIN * dt);
        for (var i = g.length - 1; i >= 0; i--) {
          var e = g[i]; e.v -= dt;
          if (e.v <= 0) { g[i] = g[g.length - 1]; g.pop(); continue; }
          e.px = e.x; e.py = e.y; e.vx *= fr; e.vy = e.vy * fr + e.p * dt;
          e.x += e.vx * dt; e.y += e.vy * dt;
        }
      },
      /* c : un canvas réservé aux étincelles — on l'efface à moitié à chaque
         image, ce qui laisse les traînées */
      tracer: function (c, w, h, dt) {
        c.globalCompositeOperation = "destination-out"; c.globalAlpha = Math.min(1, 1 - Math.exp(-6 * (dt || 0.016)) + 0.02);
        c.fillStyle = "#000"; c.fillRect(0, 0, w, h);
        c.globalCompositeOperation = "lighter"; c.lineCap = "round";
        for (var i = 0; i < g.length; i++) {
          var e = g[i], r = e.v / e.d;
          if (r < 0.4 && Math.random() < 0.35) continue;          // en mourant, ça crépite
          c.globalAlpha = Math.min(1, r * 2.2); c.strokeStyle = e.c; c.lineWidth = e.t * (0.5 + r * 0.7);
          c.beginPath(); c.moveTo(e.px, e.py); c.lineTo(e.x + 0.1, e.y); c.stroke();
        }
        c.globalAlpha = 1; c.globalCompositeOperation = "source-over";
      }
    };
  }

  /* ---------- dates, état du jour ---------- */
  function pad(n) { return (n < 10 ? "0" : "") + n; }
  function jour() { var d = new Date(); return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate()); }
  function actif() { var j = jour(); return j >= N.debut && j <= N.fin; }
  function lire(k, d) { try { var v = JSON.parse(localStorage.getItem(k)); return v == null ? d : v; } catch (x) { return d; } }
  function ecrire(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (x) {} }
  var CLE_JOUR = "motus.feux", CLE_RECORD = "motus.feux.record";
  function etatJour() { var e = lire(CLE_JOUR, null); return e && e.day === jour() ? e : null; }
  function record() { return +lire(CLE_RECORD, 0) || 0; }

  /* ---------- la fenêtre de jeu ---------- */
  var CSS = [
    "#fxBox{display:none;flex-direction:column;gap:6px;padding:4px 2px;align-self:stretch;width:100%;max-width:560px;margin:0 auto;flex:1;min-height:0;}",
    ".fx-hud{display:flex;align-items:center;gap:10px;font-weight:800;font-size:15px;padding:0 4px;}",
    ".fx-amb{flex:1;height:12px;border-radius:7px;background:var(--cell);box-shadow:inset 0 0 0 1px var(--cell-edge);overflow:hidden;}",
    ".fx-amb i{display:block;height:100%;width:100%;border-radius:7px;background:linear-gradient(90deg,#ff5a6e,#ffcf4a 45%,#7dff9b);transform-origin:left;}",
    ".fx-amb.bas{animation:fxBas .5s ease-in-out infinite alternate;} @keyframes fxBas{to{box-shadow:0 0 0 2px #ff5a6e;}}",
    ".fx-zone{flex:none;position:relative;overflow:hidden;border-radius:14px;background:#050a1c;box-shadow:inset 0 0 0 1.5px var(--cell-edge);user-select:none;-webkit-user-select:none;}",
    ".fx-zone canvas{display:block;width:100%;height:100%;}",
    ".fx-saisie{min-height:40px;text-align:center;font-size:22px;font-weight:800;letter-spacing:4px;line-height:40px;background:var(--cell);border-radius:11px;box-shadow:inset 0 0 0 1.5px var(--cell-edge);}",
    ".fx-saisie.faux{animation:shake .3s;color:var(--red);}",
    ".fx-ecran{position:absolute;inset:0;display:none;flex-direction:column;align-items:center;justify-content:safe center;gap:9px;padding:16px;text-align:center;" +
      "background:rgba(6,10,32,.72);color:#fff;border-radius:14px;z-index:2;overflow-y:auto;}",
    ".fx-ecran > *{flex:none;} .fx-ecran.show{display:flex;}",
    ".fx-ecran h3{margin:0;font-size:24px;}",
    ".fx-ecran p{margin:0;color:#c9d3f0;font-size:13.5px;line-height:1.5;max-width:380px;}",
    ".fx-ecran .gros{font-size:42px;font-weight:800;color:#ffcf4a;line-height:1.1;}",
    ".fx-ecran .btn{width:100%;max-width:290px;margin:0;padding-top:10px;padding-bottom:10px;}",
    ".fx-ecran .btn.ghost{color:#fff;box-shadow:inset 0 0 0 1.5px rgba(255,255,255,.28);}",
    ".fx-regles{display:grid;grid-template-columns:auto 1fr;gap:4px 8px;text-align:left;font-size:13px;max-width:330px;color:#dbe3f9;}",
    ".fx-etat{display:flex;flex-direction:column;gap:3px;font-size:13px;font-weight:700;background:rgba(255,255,255,.09);border-radius:11px;padding:8px 12px;width:100%;max-width:290px;}",
    ".fx-top{width:100%;max-width:320px;text-align:left;}",
    ".fx-top div{display:flex;gap:8px;padding:5px 8px;border-radius:8px;font-size:13.5px;} .fx-top div:nth-child(odd){background:rgba(255,255,255,.08);}",
    ".fx-top .rg{width:30px;font-weight:800;} .fx-top .ps{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;} .fx-top .sc{font-weight:800;}",
    ".fx-top div.moi{box-shadow:inset 0 0 0 2px #ffcf4a;}"
  ].join("\n");
  var box, zone, cv, ctx, fxCv, fx, fond, saisieEl, ecran, hudScore, hudSerie, hudAmb;
  function el(tag, cls, html) { var e = document.createElement(tag); if (cls) e.className = cls; if (html != null) e.innerHTML = html; return e; }
  function construire() {
    if (box) return;
    if (!document.getElementById("fxStyle")) { var st = el("style"); st.id = "fxStyle"; st.textContent = CSS; document.head.appendChild(st); }
    box = el("div"); box.id = "fxBox";
    box.innerHTML = '<div class="fx-hud"><span id="fxScore">🎆 0</span><div class="fx-amb" id="fxAmb" role="img" aria-label="Ambiance du public"><i></i></div><span id="fxSerie">×1</span></div>' +
      '<div class="fx-zone" id="fxZone"><canvas></canvas><div class="fx-ecran" id="fxEcran"></div></div><div class="fx-saisie" id="fxSaisie">&nbsp;</div>';
    var ref = document.getElementById("bbBox") || document.getElementById("board");
    ref.parentNode.insertBefore(box, ref.nextSibling);
    zone = box.querySelector("#fxZone"); cv = zone.querySelector("canvas"); ctx = cv.getContext("2d");
    fxCv = document.createElement("canvas"); fx = fxCv.getContext("2d");
    fond = document.createElement("canvas");
    saisieEl = box.querySelector("#fxSaisie"); ecran = box.querySelector("#fxEcran");
    hudScore = box.querySelector("#fxScore"); hudSerie = box.querySelector("#fxSerie"); hudAmb = box.querySelector("#fxAmb");
    window.addEventListener("resize", function () { if (box.style.display !== "none") mesurer(); });
  }

  /* ---------- le décor : ciel, ville enneigée, quai (dessiné une seule fois) ---------- */
  var W = 360, H = 400, DPR = 1, EAU = 0, QUAI = 0, HAUT = 0;
  function mesurer() {
    var haut = zone.getBoundingClientRect().top, clavier = document.getElementById("keyboard");
    var bas = (clavier && clavier.getBoundingClientRect().top) || window.innerHeight;
    H = Math.max(170, Math.round(bas - haut - 56)); zone.style.height = H + "px"; W = zone.clientWidth || 360;
    DPR = Math.min(2, window.devicePixelRatio || 1);
    cv.width = W * DPR; cv.height = H * DPR; ctx.setTransform(DPR, 0, 0, DPR, 0, 0);
    fxCv.width = W; fxCv.height = H;
    EAU = Math.round(H * 0.84); QUAI = Math.round(H * 0.95); HAUT = Math.round(H * 0.1);
    peindreFond();
  }
  function peindreFond() {
    fond.width = W * DPR; fond.height = H * DPR;
    var c = fond.getContext("2d"), g, i, x, a = 7; c.setTransform(DPR, 0, 0, DPR, 0, 0);
    function h() { a = (a * 16807) % 2147483647; return a / 2147483647; }     // même ville à chaque fois
    g = c.createLinearGradient(0, 0, 0, EAU); g.addColorStop(0, "#050a22"); g.addColorStop(0.65, "#141c4a"); g.addColorStop(1, "#3a2f6b");
    c.fillStyle = g; c.fillRect(0, 0, W, EAU);
    for (i = 0; i < 70; i++) { c.globalAlpha = 0.25 + h() * 0.6; c.fillStyle = "#fff"; c.beginPath(); c.arc(h() * W, h() * EAU * 0.7, 0.4 + h() * 0.9, 0, 7); c.fill(); }
    c.globalAlpha = 1;
    // immeubles, au loin puis devant, avec de la neige sur les toits
    [["#1b2350", 0.2, 0.1], ["#0d1230", 0.13, 0.1]].forEach(function (pl, k) {
      for (x = -6; x < W;) {
        var l = 20 + h() * 26, ht = H * (pl[1] * 0.45 + h() * pl[2]), y = EAU - ht;
        c.fillStyle = pl[0];
        if (h() < 0.35) { c.beginPath(); c.moveTo(x, y); c.lineTo(x + l / 2, y - l * 0.35); c.lineTo(x + l, y); c.fill(); c.strokeStyle = "rgba(235,242,255,.75)"; c.lineWidth = 2; c.beginPath(); c.moveTo(x, y); c.lineTo(x + l / 2, y - l * 0.35); c.lineTo(x + l, y); c.stroke(); }
        else { c.fillStyle = "rgba(235,242,255,.75)"; c.fillRect(x, y - 2, l - 1, 2.5); }
        c.fillStyle = pl[0]; c.fillRect(x, y, l - 1, ht);
        if (k) for (var fy = y + 6; fy < EAU - 6; fy += 8) for (var fx1 = x + 4; fx1 < x + l - 6; fx1 += 7)
          if (h() < 0.5) { c.fillStyle = h() < 0.8 ? "#ffd98a" : "#a9d4ff"; c.globalAlpha = 0.5 + h() * 0.5; c.fillRect(fx1, fy, 2.6, 3.6); c.globalAlpha = 1; }
        x += l;
      }
    });
    // la tour de l'horloge : il est minuit
    var tx = W * 0.76, th = H * 0.27, tl = 24, ty = EAU - th;
    c.fillStyle = "#262e66"; c.fillRect(tx - tl / 2, ty, tl, th);
    c.fillStyle = "#ffd98a"; for (i = 0; i < 4; i++) c.fillRect(tx - 2, ty + 34 + i * 15, 4, 7);
    c.fillStyle = "#262e66";
    c.beginPath(); c.moveTo(tx - tl / 2 - 3, ty); c.lineTo(tx, ty - 26); c.lineTo(tx + tl / 2 + 3, ty); c.fill();
    c.strokeStyle = "rgba(235,242,255,.8)"; c.lineWidth = 2; c.stroke();
    c.fillStyle = "#fff1c4"; c.beginPath(); c.arc(tx, ty + 15, 9, 0, 7); c.fill();
    c.strokeStyle = "#2a2140"; c.lineWidth = 1.6; c.beginPath(); c.moveTo(tx, ty + 15); c.lineTo(tx, ty + 8); c.moveTo(tx, ty + 15); c.lineTo(tx + 0.6, ty + 10); c.stroke();
    // l'eau
    g = c.createLinearGradient(0, EAU, 0, QUAI); g.addColorStop(0, "#2a2a66"); g.addColorStop(1, "#0a1030");
    c.fillStyle = g; c.fillRect(0, EAU, W, H - EAU);
    for (i = 0; i < 26; i++) { c.globalAlpha = 0.12 + h() * 0.2; c.fillStyle = "#ffd98a"; c.fillRect(h() * W, EAU + 3 + h() * (QUAI - EAU - 6), 6 + h() * 16, 1); }
    c.globalAlpha = 1;
  }

  /* =====================================================================
     LE SPECTACLE
     ===================================================================== */
  var DUREE = 25;                                  // secondes par tableau
  var TABLEAUX = [
    { nom: "✨ Premières étincelles", types: { simple: 1 } },
    { nom: "🎇 Les fusées doubles", types: { simple: 3, double: 2 } },
    { nom: "🔥 Les lettres brûlées", types: { simple: 2, double: 1, brulee: 3 } },
    { nom: "💨 Le vent se lève", types: { simple: 2, double: 2, brulee: 2 }, vent: 1 },
    { nom: "🥇 Les fusées d'or", types: { simple: 2, double: 2, brulee: 2, or: 2 }, vent: 0.5 },
    { nom: "🎆 Le grand bouquet", types: { simple: 1, double: 3, brulee: 3, or: 2 }, vent: 1 }
  ];
  function tableau() { return Math.min(TABLEAUX.length - 1, Math.floor(t / DUREE)); }
  function intervalle() { return Math.max(1.0, 3 - t * 0.0155); }     // secondes entre deux fusées
  function montee() { return Math.max(5, 10.5 - t * 0.04); }          // secondes jusqu'au sommet
  function fuite() { return Math.min(6, 1.2 + t * 0.024); }           // ambiance perdue par seconde
  function longueurs() { var max = Math.min(8, 4 + Math.floor(t / 20)); return [Math.max(3, max - 3), max]; }

  var ciel = moteur(), enJeu = false, sorte = "", jourCourse = "", fusees = [], textes = [], flocons = [], lueur = null;
  var t = 0, score = 0, serie = 0, meilleure = 0, tirees = 0, ratees = 0, ambiance = 100, buf = "", prochaine = 0, compte = 0, banniere = null, courant = -1, sortie = 0, raf = 0, dernier = 0;
  function multi() { return Math.min(4, 1 + Math.floor(serie / 5) * 0.5); }
  function hauteur(f) { return 1 - Math.pow(1 - Math.min(1, f.u), 1.35); }   // 0 : sur l'eau, 1 : au sommet
  function palier(p) { return p < 0.45 ? 1 : p < 0.78 ? 2 : 3; }

  function motPour(min, max) {
    var vus = fusees.map(function (f) { return f.mot; });
    var l = C.mots.filter(function (m) { return m.length >= min && m.length <= max; });
    // jamais deux mots qui commencent pareil : la première lettre désigne la fusée
    var libres = l.filter(function (m) { return vus.every(function (d) { return d[0] !== m[0]; }); });
    if (!libres.length) libres = C.mots.filter(function (m) { return vus.every(function (d) { return d[0] !== m[0]; }); });
    return libres.length ? choix(libres) : null;
  }
  function placer() {                              // le créneau le plus loin des fusées déjà là
    var mieux = W / 2, dist = -1;
    for (var i = 0; i < 8; i++) {
      var x = 44 + Math.random() * (W - 88), d = fusees.reduce(function (m, f) { return Math.min(m, Math.abs(f.x - x) + hauteur(f) * 90); }, 999);
      if (d > dist) { dist = d; mieux = x; }
    }
    return mieux;
  }
  function lancer() {
    if (fusees.length >= 7) return;
    var lg = longueurs(), ty = TABLEAUX[tableau()].types, somme = 0, k;
    for (k in ty) somme += ty[k];
    var r = Math.random() * somme, type = "simple"; for (k in ty) { r -= ty[k]; if (r <= 0) { type = k; break; } }
    var mot = type === "or" ? motPour(3, 5) : type === "brulee" ? motPour(5, 8) : motPour(lg[0], lg[1]);
    if (!mot) return;
    var br = (C.brulees || {})[mot]; if (type === "brulee" && !br) type = "simple";
    var x = placer();
    fusees.push({ x: x, x0: x, y: EAU, u: 0, T: type === "or" ? montee() * 0.6 : montee(), mot: mot, type: type, ph: Math.random() * 6,
                  cache: type === "brulee" ? choix(br) : -1,
                  teinte: type === "or" ? TEINTES[1] : choix(TEINTES), forme: type === "or" ? "saule" : choix(FORMES) });
    son("siffle");
  }

  function flash(x, y, r, c) { if (!CALME) lueur = { x: x, y: y, r: r * 2.6, c: c, v: 0.35 }; }
  /* Une fusée explose : par le joueur, ou emportée par le bouquet. */
  function exploser(f, bouquet) {
    var i = fusees.indexOf(f); if (i < 0) return;
    fusees.splice(i, 1); tirees++;
    var pl = bouquet ? 2 : palier(hauteur(f)), r = (42 + f.mot.length * 7) * (0.75 + pl * 0.25) * Math.min(1.25, W / 380);
    var gain = Math.round(f.mot.length * 10 * pl * multi() * (f.type === "or" ? 2 : 1));
    score += gain; ambiance = Math.min(100, ambiance + (bouquet ? 3 : 4 + pl * 3));
    var c = ciel.exploser(f.x, f.y, r, f.forme, f.teinte); flash(f.x, f.y, r, c[0]);
    if (pl === 3) ciel.plusTard(0.18, function () { ciel.exploser(f.x, f.y, r * 0.55, "boule", choix(TEINTES)); });
    textes.push({ x: f.x, y: f.y, v: 1, txt: (bouquet ? "" : ["Bien ", "Beau ! ", "Parfait ! "][pl - 1]) + "+" + gain, c: pl === 3 ? "#ffcf4a" : "#fff" });
    son("boum", pl); if (pl === 3) vibre(18);
    // une fusée double en libère deux petites, qui continuent de monter
    if (f.type === "double") [-1, 1].forEach(function (s) {
      var m = motPour(3, 4); if (!m) return;
      var x = Math.max(34, Math.min(W - 34, f.x + s * 46));
      fusees.push({ x: x, x0: x, y: f.y, u: Math.max(0, Math.min(0.55, f.u - 0.1)), T: montee() * 1.15, mot: m, type: "petite", cache: -1, ph: Math.random() * 6, teinte: f.teinte, forme: "boule" });
    });
    if (!bouquet) {
      serie++; meilleure = Math.max(meilleure, serie);
      if (serie % 10 === 0) grandBouquet();
    }
  }
  function grandBouquet() {
    banniere = { txt: "🎆 BOUQUET !", v: 1.8 };
    ambiance = Math.min(100, ambiance + 15); vibre([30, 40, 30]);
    fusees.slice().forEach(function (f, i) { f.prise = true; ciel.plusTard(0.12 + i * 0.13, function () { exploser(f, true); }); });
    if (serie % 20 === 10) ciel.plusTard(0.35, function () { ciel.ecrire(N.annee, W / 2, H * 0.3, Math.min(W * 0.72, 300)); son("boum", 3); });
    else for (var k = 0; k < 4; k++) (function (k) { ciel.plusTard(0.2 + k * 0.22, function () { ciel.exploser(W * (0.18 + k * 0.21), H * (0.2 + (k % 2) * 0.13), 46, choix(FORMES)); son("boum", 1); }); })(k);
  }
  function rater(f) {
    fusees.splice(fusees.indexOf(f), 1); ratees++; serie = 0; ambiance -= f.type === "petite" ? 10 : 20;
    for (var i = 0; i < 10; i++) ciel.etincelle(f.x + (Math.random() - 0.5) * 8, f.y, "#8d93a8");
    textes.push({ x: f.x, y: f.y + 16, v: 1, txt: "Pschitt…", c: "#b6bdd6" }); son("absent");
  }

  /* ---------- l'image ---------- */
  function arrondi(x, y, w, h, r) {
    ctx.beginPath(); ctx.moveTo(x + r, y); ctx.arcTo(x + w, y, x + w, y + h, r); ctx.arcTo(x + w, y + h, x, y + h, r); ctx.arcTo(x, y + h, x, y, r); ctx.arcTo(x, y, x + w, y, r); ctx.closePath();
  }
  function dessinerFusee(f) {
    var inc = Math.sin(t * 2 + f.ph) * 0.06 + (f.dx || 0) * 0.02, e = f.type === "petite" ? 0.7 : f.type === "or" ? 1.1 : 1;
    ctx.save(); ctx.translate(f.x, f.y); ctx.rotate(inc); ctx.scale(e, e);
    ctx.strokeStyle = "#8a6a45"; ctx.lineWidth = 1.6; ctx.beginPath(); ctx.moveTo(2.5, 4); ctx.lineTo(2.5, 22); ctx.stroke();       // la baguette
    ctx.fillStyle = f.teinte[0]; ctx.fillRect(-4, -8, 8, 16);
    ctx.fillStyle = "rgba(255,255,255,.85)"; ctx.fillRect(-4, -3, 8, 2.4); ctx.fillRect(-4, 3, 8, 2.4);
    ctx.fillStyle = f.type === "double" ? "#5cc8ff" : f.type === "or" ? "#fff3c4" : "#d7263d";
    ctx.beginPath(); ctx.moveTo(-6, -8); ctx.lineTo(0, -17); ctx.lineTo(6, -8); ctx.fill();
    if (f.type === "double") { ctx.fillStyle = f.teinte[1]; ctx.fillRect(-8, -2, 3.4, 11); ctx.fillRect(4.8, -2, 3.4, 11); }
    var fl = 7 + Math.random() * 6; ctx.fillStyle = "#ffb03a"; ctx.beginPath(); ctx.moveTo(-3, 8); ctx.lineTo(0, 8 + fl); ctx.lineTo(3, 8); ctx.fill();
    ctx.restore();
  }
  /* Les étiquettes : sous la fusée, décalées si deux se chevauchent. */
  function dessinerMots() {
    var poses = [];
    fusees.slice().sort(function (a, b) { return a.y - b.y; }).forEach(function (f) {
      var fs = Math.max(13, Math.min(17, W / 23)), vise = buf && f.mot.indexOf(buf) === 0;
      ctx.font = "800 " + fs + "px system-ui,-apple-system,'Segoe UI',sans-serif";
      var ls = f.mot.split("").map(function (ch, i) { return i === f.cache && !(vise && buf.length > i) ? "?" : ch; });
      var lg = ls.map(function (ch) { return ctx.measureText(ch).width + 1.4; }), tw = lg.reduce(function (a, b) { return a + b; }, 0);
      var w = tw + 14, h = fs * 1.5, x = Math.max(3, Math.min(W - w - 3, f.x - w / 2)), y = Math.min(f.y + 24, H - h - 4);
      for (var n = 0; n < 8; n++) {
        var gene = poses.filter(function (q) { return x < q.x + q.w + 2 && q.x < x + w + 2 && y < q.y + q.h + 2 && q.y < y + h + 2; })[0];
        if (!gene) break; y = gene.y + gene.h + 3;
      }
      poses.push({ x: x, y: y, w: w, h: h });
      ctx.globalAlpha = f.prise ? 0.4 : 1;
      ctx.fillStyle = f.type === "or" ? "#fff0b8" : "#fff"; ctx.strokeStyle = vise ? "#d7263d" : f.type === "or" ? "#e0a400" : "#5b67a8"; ctx.lineWidth = vise ? 2.6 : 1.5;
      arrondi(x, y, w, h, 6); ctx.fill(); ctx.stroke();
      ctx.textBaseline = "middle"; ctx.textAlign = "left"; var cx = x + 7;
      ls.forEach(function (ch, i) {
        ctx.fillStyle = vise && i < buf.length ? "#d7263d" : ch === "?" ? "#c06a00" : "#16203f";
        ctx.fillText(ch, cx, y + h / 2 + 1); cx += lg[i];
      });
      ctx.globalAlpha = 1;
    });
  }
  function dessinerPublic() {
    var n = Math.round(W / 15), joie = Math.max(0, ambiance) / 100;
    ctx.fillStyle = "#04060f"; ctx.fillRect(0, QUAI, W, H - QUAI);
    for (var i = 0; i < n; i++) {
      var x = (i + 0.5) * W / n + Math.sin(i * 7.3) * 4, saut = CALME ? 0 : Math.abs(Math.sin(t * (4 + i % 3) + i * 1.7)) * 5 * joie, y = QUAI - 3 - saut - (i % 3) * 2;
      ctx.beginPath(); ctx.arc(x, y, 4.2, 0, 7); ctx.fill(); ctx.fillRect(x - 5, y + 3, 10, 14);
      if (i % 4 === 0) { ctx.fillStyle = "#d7263d"; ctx.beginPath(); ctx.moveTo(x - 4.4, y - 2); ctx.lineTo(x + 2, y - 9); ctx.lineTo(x + 4.4, y - 2); ctx.fill(); ctx.fillStyle = "#04060f"; }   // bonnet de Noël
      if (joie > 0.55 && i % 2) { ctx.strokeStyle = "#04060f"; ctx.lineWidth = 2.4; ctx.beginPath(); ctx.moveTo(x - 4, y + 5); ctx.lineTo(x - 8, y - 6); ctx.moveTo(x + 4, y + 5); ctx.lineTo(x + 8, y - 6); ctx.stroke(); }
    }
  }
  function texte(txt, fs, a, y, c) {
    ctx.globalAlpha = Math.max(0, Math.min(1, a)); ctx.font = "800 " + fs + "px system-ui,-apple-system,'Segoe UI',sans-serif"; ctx.textAlign = "center"; ctx.textBaseline = "middle";
    ctx.lineWidth = 5; ctx.lineJoin = "round"; ctx.strokeStyle = "rgba(5,8,26,.85)"; ctx.strokeText(txt, W / 2, y); ctx.fillStyle = c || "#fff"; ctx.fillText(txt, W / 2, y);
    ctx.globalAlpha = 1;
  }
  function dessiner(dt) {
    ctx.globalAlpha = 1; ctx.drawImage(fond, 0, 0, W, H);
    // les paliers de hauteur, discrets
    if (enJeu) {
      var y3 = EAU - 0.78 * (EAU - HAUT), y2 = EAU - 0.45 * (EAU - HAUT), g = ctx.createLinearGradient(0, 0, 0, y3);
      g.addColorStop(0, "rgba(255,190,60,0)"); g.addColorStop(0.55, "rgba(255,190,60,0)"); g.addColorStop(1, "rgba(255,190,60,.2)"); ctx.fillStyle = g; ctx.fillRect(0, 0, W, y3);
      ctx.setLineDash([4, 6]); ctx.lineWidth = 1; ctx.font = "800 11px system-ui,sans-serif"; ctx.textAlign = "left"; ctx.textBaseline = "alphabetic";
      ctx.strokeStyle = "rgba(255,207,74,.55)"; ctx.beginPath(); ctx.moveTo(0, y3); ctx.lineTo(W, y3); ctx.stroke(); ctx.fillStyle = "rgba(255,207,74,.9)"; ctx.fillText("×3", 5, y3 - 4);
      ctx.strokeStyle = "rgba(255,255,255,.22)"; ctx.beginPath(); ctx.moveTo(0, y2); ctx.lineTo(W, y2); ctx.stroke(); ctx.fillStyle = "rgba(255,255,255,.6)"; ctx.fillText("×2", 5, y2 - 4);
      ctx.setLineDash([]);
    }
    if (lueur) {
      lueur.v -= dt || 0;
      if (lueur.v <= 0) lueur = null;
      else { var gl = ctx.createRadialGradient(lueur.x, lueur.y, 0, lueur.x, lueur.y, lueur.r); gl.addColorStop(0, lueur.c); gl.addColorStop(1, "rgba(0,0,0,0)"); ctx.globalAlpha = lueur.v * 0.7; ctx.fillStyle = gl; ctx.fillRect(0, 0, W, H); ctx.globalAlpha = 1; }
    }
    ciel.tracer(fx, W, H, dt);
    ctx.globalCompositeOperation = "lighter"; ctx.drawImage(fxCv, 0, 0);
    // le reflet dans l'eau
    ctx.save(); ctx.beginPath(); ctx.rect(0, EAU, W, QUAI - EAU); ctx.clip(); ctx.globalAlpha = 0.4; var k = 0.2; ctx.translate(0, EAU * (1 + k)); ctx.scale(1, -k); ctx.drawImage(fxCv, 0, 0); ctx.restore();
    ctx.globalCompositeOperation = "source-over";
    fusees.forEach(dessinerFusee);
    // la neige de Noël tombe encore
    ctx.fillStyle = "rgba(255,255,255,.7)";
    flocons.forEach(function (f) { f.y += f.v * (CALME ? 0 : dt || 0); f.x += Math.sin(t + f.p) * 0.1; if (f.y > 1) { f.y = 0; f.x = Math.random() * W; } ctx.beginPath(); ctx.arc(f.x, f.y * H, f.r, 0, 7); ctx.fill(); });
    dessinerPublic();
    for (var i = textes.length - 1; i >= 0; i--) {
      var x = textes[i]; x.v -= (dt || 0) * 1.1; if (x.v <= 0) { textes.splice(i, 1); continue; }
      ctx.globalAlpha = Math.min(1, x.v * 2); ctx.font = "800 15px system-ui,sans-serif"; ctx.textAlign = "center"; ctx.textBaseline = "middle";
      var tx = Math.max(56, Math.min(W - 56, x.x)), ty = Math.max(12, x.y - (1 - x.v) * 26); ctx.lineWidth = 4; ctx.strokeStyle = "rgba(5,8,26,.8)"; ctx.strokeText(x.txt, tx, ty); ctx.fillStyle = x.c; ctx.fillText(x.txt, tx, ty);
    }
    ctx.globalAlpha = 1; dessinerMots();
    if (compte > 0) texte(compte > 0.5 ? String(Math.ceil(compte - 0.5)) : "Feu !", 60, 1, H * 0.42);
    if (banniere) texte(banniere.txt, 23, Math.min(1, banniere.v * 1.5), H * 0.5, "#ffcf4a");
    if (sortie > 0) texte("Le public rentre se coucher…", Math.min(22, W / 16), 1, H * 0.42);
  }

  /* ---------- le déroulé ---------- */
  function son(n, i) { if (P().son) P().son(n, i); }
  function vibre(ms) { if (P().vibrate) P().vibrate(ms); }
  function majHud() {
    hudScore.textContent = "🎆 " + score;
    hudSerie.textContent = "×" + String(multi()).replace(".", ",") + (serie ? " · " + serie : "");
    hudAmb.firstChild.style.transform = "scaleX(" + Math.max(0, ambiance) / 100 + ")";
    hudAmb.classList.toggle("bas", enJeu && ambiance < 30);
  }
  function majSaisie() { saisieEl.textContent = buf || " "; }
  // la fusée visée n'est plus là : la saisie repart de zéro, sinon plus aucune lettre ne passerait
  function purger() { if (buf && !fusees.some(function (f) { return !f.prise && f.mot.indexOf(buf) === 0; })) { buf = ""; majSaisie(); } }
  function avancer(dt) {
    ciel.avancer(dt);
    if (banniere) { banniere.v -= dt; if (banniere.v <= 0) banniere = null; }
    if (sortie > 0) { sortie -= dt; t += dt; if (sortie <= 0) fin(); return; }
    if (compte > 0) { compte -= dt; return; }
    t += dt;
    if (tableau() !== courant) { courant = tableau(); banniere = { txt: TABLEAUX[courant].nom, v: 2.2 }; if (courant) son("niveau"); }
    ambiance -= fuite() * dt;
    prochaine -= dt; if (prochaine <= 0 || !fusees.length) { lancer(); prochaine = intervalle(); }
    var vent = (TABLEAUX[courant].vent || 0) * 30;
    fusees.slice().forEach(function (f) {
      if (!f.prise) f.u += dt / f.T;
      var x = Math.max(30, Math.min(W - 30, f.x0 + Math.sin(t * 0.9 + f.ph) * vent)); f.dx = (x - f.x) / Math.max(dt, 0.001) * 0.1; f.x = x;
      f.y = EAU - hauteur(f) * (EAU - HAUT);
      if (!CALME && Math.random() < dt * 40) ciel.etincelle(f.x, f.y + 12, f.type === "or" ? "#fff0a0" : "#ffb03a");
      if (f.u >= 1 && !f.prise) rater(f);
    });
    purger();
    if (ambiance <= 0) { ambiance = 0; sortie = 1.5; buf = ""; majSaisie(); fusees = []; son("perdu"); }
  }
  /* Entre deux spectacles, le ciel vit derrière l'écran d'accueil et de fin. */
  var repos = 0, reposM = 0, prochainRepos = 0;
  function auRepos() {
    cancelAnimationFrame(repos); if (CALME) return;
    fusees = []; textes = []; banniere = null; lueur = null; reposM = 0; prochainRepos = 0.3;
    repos = requestAnimationFrame(function tour(m) {
      if (enJeu || !box || box.style.display === "none") return;
      var dt = reposM ? Math.min(0.05, Math.max(0, (m - reposM) / 1000)) : 0.016; reposM = m; t += dt; prochainRepos -= dt;
      if (prochainRepos <= 0) { ciel.exploser(W * (0.12 + Math.random() * 0.76), H * (0.1 + Math.random() * 0.35), 60 + Math.random() * 45); prochainRepos = 0.9 + Math.random() * 0.9; }
      ciel.avancer(dt); dessiner(dt); repos = requestAnimationFrame(tour);
    });
  }
  function enPause() { return !!document.querySelector(".overlay.open"); }
  function boucle(m) {
    if (!enJeu) return;
    var dt = Math.min(0.05, Math.max(0, (m - dernier) / 1000)); dernier = m;
    // une fenêtre ouverte (menu, profil…) met le spectacle en pause
    if (enPause()) { raf = requestAnimationFrame(boucle); return; }
    var avant = Math.floor(t);
    avancer(dt); if (!enJeu) return;
    dessiner(dt); majHud();
    if (sorte === "jour" && Math.floor(t) !== avant) garder();
    raf = requestAnimationFrame(boucle);
  }
  // le score en cours, au cas où la page se ferme avant la fin
  function garder() { ecrire(CLE_JOUR, { day: jourCourse, commence: true, fait: false, score: score, tirees: tirees, serie: meilleure }); }

  function touche(a) {
    if (enPause()) return;
    if (!enJeu) { if (a === "enter" && ecran && ecran.classList.contains("show")) { var b = ecran.querySelector(".btn"); if (b) b.click(); } return; }
    if (compte > 0 || sortie > 0) return;
    if (a === "back") { buf = buf.slice(0, -1); majSaisie(); return; }
    if (a === "enter") { buf = ""; majSaisie(); return; }
    if (!/^[A-Z]$/.test(a)) return;
    var essai = buf + a, l = fusees.filter(function (f) { return !f.prise && f.mot.indexOf(essai) === 0; });
    if (!l.length) {
      // une faute coupe la série : on vise, on ne mitraille pas
      serie = 0; ambiance -= 2; saisieEl.classList.remove("faux"); void saisieEl.offsetWidth; saisieEl.classList.add("faux"); son("refuse"); return;
    }
    buf = essai; son("touche");
    var f = l.filter(function (x) { return x.mot === buf; })[0];
    if (f) { buf = ""; exploser(f, false); }
    majSaisie(); majHud();
  }

  /* ---------- écrans ---------- */
  function montrer(h) {
    ecran.innerHTML = h; ecran.classList.add("show");
    ecran.querySelectorAll("[data-fx]").forEach(function (b) {
      b.addEventListener("click", function () { var a = b.dataset.fx; if (a === "top") classement(); else if (a === "accueil") accueil(); else if (a === "partage") partager(); else demarrer(a); });
    });
  }
  function accueil() {
    var j = etatJour(), fait = !!(j && j.fait), serre = H < 330;     // petit écran : les boutons d'abord
    var regles = '<div class="fx-regles">' +
      '<span>⌨️</span><span><b>Tape le mot</b> d\'une fusée pour la faire exploser</span>' +
      '<span>⬆️</span><span><b>Plus elle est haute, plus elle rapporte</b> : ×1, ×2, ×3. Trop tard, elle fait pschitt</span>' +
      '<span>👏</span><span><b>Garde l\'ambiance</b> : à zéro, le public rentre</span>' +
      '<span>🔥</span><span><b>10 explosions sans faute</b> : le bouquet fait tout sauter</span></div>';
    montrer('<h3>🎆 Feu d\'artifice</h3>' + (serre ? '' : regles) + '<div class="fx-etat"><span>' + (fait ? "✓ Spectacle du jour : " + (j.score || 0) + " points" : "🎟️ Spectacle du jour : disponible") + '</span><span>🏆 Ton record : ' + record() + '</span></div>' +
      (fait ? '' : '<button class="btn" data-fx="jour">Allumer la mèche !</button>') +
      '<button class="btn' + (fait ? '' : ' ghost') + '" data-fx="repetition">Répétition</button>' +
      '<button class="btn ghost" data-fx="top">🏆 Classement du jour</button>' + (serre ? regles : '') +
      '<p style="font-size:12px">Le spectacle du jour compte pour l\'XP, le classement et le jeton d\'indice (dès ' + C.seuilJeton + ' points). La répétition est libre.</p>');
  }
  function classement() {
    montrer('<h3>🏆 Classement du jour</h3><div class="fx-top"><p>Chargement…</p></div><button class="btn ghost" data-fx="accueil">Retour</button>');
    var bx = ecran.querySelector(".fx-top"), Pr = window.Profile;
    (Pr && Pr.topDuJour ? Pr.topDuJour("feux", jour()) : Promise.resolve(null)).then(function (l) {
      if (!l) { bx.innerHTML = '<p>Le classement demande une connexion.</p>'; return; }
      if (!l.length) { bx.innerHTML = '<p>Personne n\'a encore tiré son feu aujourd\'hui. À toi l\'honneur !</p>'; return; }
      var moi = ((Pr.state && Pr.state.pseudo) || "").trim(); bx.innerHTML = "";
      l.forEach(function (r, i) {
        var d = el("div"), p = String(r.pseudo || "Anonyme"); if (moi && p === moi) d.className = "moi";
        [["rg", ["🥇", "🥈", "🥉"][i] || (i + 1) + "."], ["ps", p], ["sc", String(r.tries || 0)]].forEach(function (x) { var s = el("span", x[0]); s.textContent = x[1]; d.appendChild(s); });
        bx.appendChild(d);
      });
    });
  }
  var bilan = null;
  function partager() {
    if (P().partager) P().partager("🎆 Mot en Six — Feu d'artifice du Nouvel An\n⭐ " + bilan.score + " points · 💥 " + bilan.tirees + " fusées · 🔥 série de " + bilan.serie +
      "\nBonne année ! À toi d'allumer la mèche :\n" + (P().lienPartage ? P().lienPartage("?mode=feux&src=partfeux") : ""));
  }
  function demarrer(s) {
    if (!actif()) { if (P().toast) P().toast("Le feu d'artifice est terminé 🎆", 2400); return; }
    if (s === "jour" && (etatJour() || {}).fait) { accueil(); return; }
    sorte = s; jourCourse = jour(); enJeu = true;
    fusees = []; textes = []; ciel.vider(); lueur = null; banniere = null; buf = ""; sortie = 0; courant = -1;
    t = 0; score = 0; serie = 0; meilleure = 0; tirees = 0; ratees = 0; ambiance = 100; prochaine = 0; compte = 3.4;
    if (s === "jour") garder();
    ecran.classList.remove("show");
    if (document.activeElement && document.activeElement.blur) document.activeElement.blur();
    mesurer(); majHud(); majSaisie();
    dernier = performance.now(); raf = requestAnimationFrame(boucle);
    if (P().mesure) P().mesure("partie:feux");
  }
  /* Le spectacle du jour est fini : on l'enregistre une seule fois. */
  function conclure(o) {
    var l = [];
    ecrire(CLE_JOUR, { day: o.jour, commence: true, fait: true, score: o.score });
    if (o.score > record()) { ecrire(CLE_RECORD, o.score); if (o.score) l.push("🏆 Nouveau record personnel !"); }
    var Pr = window.Profile, gagne = o.score >= C.seuilJeton;
    if (Pr) {
      if (Pr.feuxDone) Pr.feuxDone(o);
      var xp = Math.min(50, Math.round(o.score / 100));
      if (xp > 0 && Pr.ajouterXp) { Pr.ajouterXp(xp, "feux"); l.push("+" + xp + " XP"); }
      if (o.score > 0 && Pr.submitDaily) Pr.submitDaily({ game: "feux", day: o.jour, tries: Math.min(o.score, 32000), won: gagne });
    }
    if (gagne) { if (P().jetonDuJour) P().jetonDuJour("feux", o.jour); if (P().mesure) P().mesure("gagne:feux"); }
    else l.push("💡 Jeton d'indice du jour dès " + C.seuilJeton + " points");
    return l;
  }
  function fin() {
    enJeu = false; cancelAnimationFrame(raf); buf = ""; compte = 0; sortie = 0; majSaisie(); majHud(); hudAmb.classList.remove("bas"); auRepos();
    bilan = { score: score, tirees: tirees, ratees: ratees, serie: meilleure, jour: jourCourse };
    var l = sorte === "jour" ? conclure(bilan) : ["Répétition : ce spectacle ne compte pas."];
    if (sorte === "jour") son(score >= C.seuilJeton ? "gagne" : "touche");
    var fait = (etatJour() || {}).fait;
    montrer('<h3>' + (score >= C.seuilJeton ? "Quel spectacle !" : "Fin du spectacle") + '</h3><div class="gros">' + score + '</div>' +
      '<p>💥 ' + tirees + ' fusée' + (tirees > 1 ? "s" : "") + ' · 💨 ' + ratees + ' pschitt · 🔥 série de ' + meilleure +
      '<br>Dernier tableau : ' + TABLEAUX[Math.max(0, courant)].nom + '</p><p>' + l.join("<br>") + '</p>' +
      (fait ? '' : '<button class="btn" data-fx="jour">Spectacle du jour</button>') +
      '<button class="btn' + (fait ? '' : ' ghost') + '" data-fx="repetition">Répétition</button>' +
      (sorte === "jour" ? '<button class="btn ghost" data-fx="partage">📤 Partager</button>' : '') +
      '<button class="btn ghost" data-fx="top">🏆 Classement du jour</button>');
  }

  /* ---------- ouverture et arrêt (appelés par index.html) ---------- */
  // la ligne « mode / chrono » ne sert pas ici : sa place revient au ciel
  function cacherHud(oui) { var l = document.getElementById("hud"); if (l) l.style.display = oui ? "none" : ""; }
  function ouvrir() {
    construire(); box.style.display = "flex"; cacherHud(true); mesurer();
    flocons = []; for (var i = 0; i < 26; i++) flocons.push({ x: Math.random() * W, y: Math.random(), v: 0.03 + Math.random() * 0.05, r: 0.7 + Math.random() * 1.3, p: Math.random() * 6 });
    fusees = []; textes = []; ciel.vider(); t = 0; compte = 0; sortie = 0; ambiance = 100; score = 0; serie = 0; courant = 0; buf = "";
    dessiner(0); majHud(); majSaisie(); auRepos();
    // un spectacle du jour interrompu (page fermée) est compté tel quel ;
    // si aucune fusée n'avait encore explosé, il reste à faire
    var j = lire(CLE_JOUR, null);
    if (j && j.commence && !j.fait && !j.score) ecrire(CLE_JOUR, null);
    else if (j && j.commence && !j.fait) conclure({ jour: j.day, score: j.score || 0, tirees: j.tirees || 0, serie: j.serie || 0 });
    accueil();
    if (!(etatJour() || {}).fait && window.Profile && Profile.resultatJour) {
      var d = jour();
      Profile.resultatJour("feux", d).then(function (r) {
        if (!r) return;
        ecrire(CLE_JOUR, { day: d, commence: true, fait: true, score: r.tries || 0 });
        if (enJeu && sorte === "jour") { sorte = "repetition"; if (P().toast) P().toast("Spectacle du jour déjà fait sur un autre appareil : celui-ci est une répétition.", 3400); }
        else if (!enJeu && box.style.display !== "none") accueil();
      });
    }
  }
  function arreter() {
    if (enJeu && sorte === "jour") fin();
    enJeu = false; cancelAnimationFrame(raf); fusees = []; ciel.vider();
    cancelAnimationFrame(repos);
    if (box && box.style.display !== "none") cacherHud(false);
    if (box) { box.style.display = "none"; ecran.classList.remove("show"); }
  }

  window.Feux = {
    actif: actif, ouvrir: ouvrir, arreter: arreter, touche: touche, moteur: moteur, tableaux: TABLEAUX,
    get enJeu() { return enJeu; },
    faitAujourdhui: function () { return !!(etatJour() || {}).fait; },
    // tests : état du spectacle, et avance rapide en répétition
    get etat() { return { t: t, score: score, serie: serie, ambiance: ambiance, compte: compte, sorte: sorte, tableau: courant, buf: buf, tirees: tirees, ratees: ratees,
      fusees: fusees.filter(function (f) { return !f.prise; }).map(function (f) { return { mot: f.mot, p: hauteur(f), type: f.type }; }) }; },
    _aller: function (s) { if (enJeu && sorte !== "jour") t = s; },
    _avancer: function (dt) { if (enJeu) avancer(dt); }
  };
})();
