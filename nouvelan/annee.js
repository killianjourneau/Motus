/* Mot en Six — « Bonne année », le mini-jeu de janvier (du 1er au 31)
 *
 * Un jeu de réflexion, sans chrono : le cadran d'une horloge porte six ou
 * sept lettres, on les relie au doigt pour former les mots d'une petite
 * grille de mots croisés. Chaque mot trouvé fait avancer les aiguilles, et la
 * grille complète sonne minuit.
 *
 *  - une grille du jour, la même pour tout le monde ; on peut la quitter et
 *    la reprendre. Chaque grille du jour terminée allume un mois de l'année
 *    et son vœu : douze grilles en janvier, et l'année est complète ;
 *  - les mots valables absents de la grille remplissent la coupe : cinq mots,
 *    un indice offert ;
 *  - trois étoiles sans indice, deux avec un ou deux, une au-delà. Rien ne
 *    dépend de la vitesse.
 *
 * Trois façons de jouer : glisser d'une lettre à l'autre, toucher les lettres
 * une à une puis le mot, ou taper au clavier.
 * Données : dico/motus-annee.js. Étincelles : Feux.moteur (nouvelan/feux.js).
 */
(function () {
  "use strict";
  var A = window.MOTUS_ANNEE;
  if (!A) return;
  var P = function () { return window.MotusPont || {}; };
  var CALME = !!(window.matchMedia && matchMedia("(prefers-reduced-motion: reduce)").matches);
  var COUPE = 5;                                    // mots bonus pour un indice

  /* ---------- dates, sauvegarde ---------- */
  function pad(n) { return (n < 10 ? "0" : "") + n; }
  function jour() { var d = new Date(); return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate()); }
  function actif() { var j = jour(); return j >= A.debut && j <= A.fin; }
  function numero() { return Math.max(1, Math.min(A.grilles.length, +jour().slice(8))); }
  function dernier() { return jour() >= A.fin; }
  function lire(k, d) { try { var v = JSON.parse(localStorage.getItem(k)); return v == null ? d : v; } catch (x) { return d; } }
  function ecrire(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (x) {} }
  // { annee, faites: { "3": étoiles }, cours: { "4": partie } } — une partie se reprend
  var CLE = "motus.annee";
  function sauve() { var s = lire(CLE, null); return s && s.annee === A.annee ? s : { annee: A.annee, faites: {}, cours: {} }; }
  function nbFaites(s) { return Object.keys((s || sauve()).faites).length; }

  /* ---------- la fenêtre ---------- */
  var CSS = [
    "#anjBox{display:none;flex:1 1 auto;min-height:400px;position:relative;flex-direction:column;align-self:stretch;width:100%;max-width:560px;margin:0 auto;overflow:hidden;border-radius:16px;color:#fff;background:#0a1136;user-select:none;-webkit-user-select:none;touch-action:none;}",
    "#anjBox > canvas{position:absolute;inset:0;width:100%;height:100%;pointer-events:none;}",
    ".anj-haut{position:relative;display:flex;align-items:center;gap:8px;height:40px;padding:0 12px;font-weight:800;font-size:14px;}",
    ".anj-haut span:nth-child(2){flex:1;text-align:center;color:#ffe9b0;} .anj-haut button{border:none;background:none;color:inherit;font:inherit;height:40px;padding:0;cursor:pointer;}",
    ".anj-grille{position:relative;flex:1;min-height:0;} .anj-plan{position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);}",
    ".anj-c{position:absolute;display:grid;place-items:center;border-radius:22%;background:rgba(214,226,255,.13);box-shadow:inset 0 0 0 1.5px rgba(214,226,255,.32);font-weight:900;color:transparent;}",
    ".anj-c.vu{color:#fff;background:rgba(214,226,255,.26);} .anj-c.ok{color:#3a2300;background:linear-gradient(180deg,#ffe28a,#ffc23a);box-shadow:inset 0 -2px 0 rgba(120,70,0,.35);}",
    ".anj-c.pop{animation:anjPop .42s both cubic-bezier(.3,1.7,.5,1);} @keyframes anjPop{from{transform:scale(.3) rotate(-10deg);}}",
    ".anj-c.deja{animation:anjDeja .4s;} @keyframes anjDeja{50%{transform:scale(1.18);}}",
    ".anj-mot{position:relative;height:44px;display:flex;align-items:center;justify-content:center;}",
    ".anj-mot button{min-width:44px;height:38px;border:none;border-radius:19px;padding:0 18px;background:#ffcf4a;color:#3a2300;font-family:inherit;font-weight:900;font-size:20px;line-height:1;letter-spacing:3px;cursor:pointer;}",
    ".anj-mot button:empty{visibility:hidden;} .anj-mot button.dit{background:rgba(10,17,54,.78);color:#ffe9b0;font-size:15px;letter-spacing:0;font-weight:700;} .anj-mot button.non{animation:shake .35s;background:#ff8c8c;}",
    ".anj-mot button.tape::after{content:' ✓';}",
    ".anj-bas{position:relative;display:flex;align-items:flex-end;justify-content:center;padding-bottom:14px;}",
    ".anj-cad{position:relative;flex:none;touch-action:none;cursor:pointer;} .anj-cad svg{position:absolute;inset:0;width:100%;height:100%;overflow:visible;pointer-events:none;}",
    ".anj-l{position:absolute;display:grid;place-items:center;border-radius:50%;border:none;padding:0;background:#fffaf0;color:#1b2352;font-family:inherit;font-weight:900;box-shadow:0 2px 0 #c9b27a,0 0 0 2px #e3c57b;transition:left .3s,top .3s,background .1s;pointer-events:none;}",
    ".anj-l.sel{background:#d7263d;color:#fff;box-shadow:0 2px 0 #8d1424,0 0 0 3px #ffcf4a;}",
    ".anj-cote{flex:1;display:flex;flex-direction:column;align-items:center;gap:10px;min-width:0;}",
    ".anj-rond{position:relative;width:52px;height:52px;border-radius:50%;border:none;background:rgba(10,17,54,.72);box-shadow:inset 0 0 0 1.5px rgba(255,255,255,.35);color:#fff;font-size:23px;cursor:pointer;display:grid;place-items:center;}",
    ".anj-rond i{position:absolute;right:-5px;top:-5px;min-width:22px;height:22px;padding:0 5px;border-radius:11px;background:#ffcf4a;color:#3a2300;font:800 13px/22px system-ui,sans-serif;text-align:center;}",
    ".anj-verre{width:56px;border:none;border-radius:16px;padding:5px 0 4px;background:rgba(10,17,54,.72);box-shadow:inset 0 0 0 1.5px rgba(255,255,255,.35);color:#ffe9b0;font-family:inherit;font-weight:800;font-size:15px;line-height:1.2;cursor:pointer;}",
    ".anj-coupe{display:block;width:40px;height:52px;margin:0 auto;} .anj-verre.pop{animation:anjDeja .4s;}",
    ".anj-ecran{position:absolute;inset:0;z-index:3;display:none;flex-direction:column;align-items:center;justify-content:safe center;gap:10px;padding:16px 14px;overflow-y:auto;text-align:center;background:rgba(7,12,40,.82);touch-action:pan-y;}",
    ".anj-ecran.show{display:flex;} .anj-ecran > *{flex:none;} .anj-ecran h3{margin:0;font-size:25px;} .anj-ecran p{margin:0;font-size:14px;line-height:1.5;color:#d5def8;max-width:380px;}",
    ".anj-ecran .btn{width:100%;max-width:300px;margin:0;} .anj-ecran .btn.ghost{color:#fff;box-shadow:inset 0 0 0 1.5px rgba(255,255,255,.32);}",
    ".anj-an{display:grid;grid-template-columns:repeat(4,1fr);gap:7px;width:100%;max-width:340px;}",
    ".anj-m{border:none;border-radius:12px;padding:7px 2px 6px;background:rgba(255,255,255,.07);box-shadow:inset 0 0 0 1.5px rgba(255,255,255,.13);color:#8e9cc9;font-family:inherit;font-weight:700;font-size:11.5px;line-height:1.3;} .anj-m b{display:block;font-size:22px;line-height:1.25;filter:grayscale(1) brightness(.6);opacity:.55;}",
    ".anj-m.on{color:#3a2300;background:linear-gradient(180deg,#ffe9a8,#ffcb52);box-shadow:none;cursor:pointer;} .anj-m.on b{filter:none;opacity:1;}",
    ".anj-carte{width:100%;max-width:300px;border-radius:18px;padding:18px 16px;background:linear-gradient(180deg,#fff8e6,#ffe3a1);color:#3a2300;box-shadow:0 10px 34px rgba(0,0,0,.45);animation:anjCarte .6s both cubic-bezier(.2,1.3,.4,1);} @keyframes anjCarte{from{transform:rotateX(80deg) translateY(30px);opacity:0;}}",
    ".anj-carte .e{font-size:50px;line-height:1.15;} .anj-carte b{display:block;font-size:20px;margin:2px 0 4px;} .anj-carte p{color:#5b3b05;font-size:15.5px;}",
    ".anj-et{font-size:30px;letter-spacing:4px;line-height:1;} .anj-et i{font-style:normal;opacity:.22;filter:grayscale(1);}",
    ".anj-jours{display:grid;grid-template-columns:repeat(7,1fr);gap:6px;width:100%;max-width:340px;} .anj-jours button{height:44px;border:none;border-radius:10px;background:rgba(255,255,255,.12);color:#fff;font-family:inherit;font-weight:800;font-size:15px;cursor:pointer;} .anj-jours button.on{background:#ffcb52;color:#3a2300;}",
    "@media (prefers-reduced-motion:reduce){.anj-verre.pop,.anj-c.pop,.anj-c.deja,.anj-carte,.anj-mot button.non{animation:none;}}"
  ].join("\n");
  function el(t, c, h) { var e = document.createElement(t); if (c) e.className = c; if (h != null) e.innerHTML = h; return e; }
  var box, fond, fx, plan, zoneG, motEl, cad, svg, ecran, W = 360, H = 600, DPR = 1, D = 240;
  function $(s) { return box.querySelector(s); }
  function construire() {
    if (box) return;
    if (!document.getElementById("anjStyle")) { var st = el("style"); st.id = "anjStyle"; st.textContent = CSS; document.head.appendChild(st); }
    box = el("div"); box.id = "anjBox";
    box.innerHTML = '<canvas></canvas>' +
      '<div class="anj-haut"><button data-a="menu" aria-label="Retour à l\'accueil du mode">‹ Année</button><span></span><span class="anj-nb"></span></div>' +
      '<div class="anj-grille"><div class="anj-plan"></div></div><div class="anj-mot"><button aria-live="polite"></button></div>' +
      '<div class="anj-bas"><div class="anj-cote"><button class="anj-verre" data-a="coupe"><svg class="anj-coupe" viewBox="0 0 44 64" aria-hidden="true"></svg><span></span></button><button class="anj-rond" data-a="melange" aria-label="Mélanger les lettres">⟳</button></div>' +
      '<div class="anj-cad"><svg viewBox="-100 -100 200 200" aria-hidden="true"></svg></div>' +
      '<div class="anj-cote"><button class="anj-rond" data-a="indice" aria-label="Révéler une lettre">💡<i></i></button></div></div>' +
      '<canvas></canvas><div class="anj-ecran"></div>';
    var ref = document.getElementById("bbBox") || document.getElementById("board"); ref.parentNode.insertBefore(box, ref.nextSibling);
    var cs = box.querySelectorAll("canvas"); fond = cs[0]; fx = cs[1];
    zoneG = $(".anj-grille"); plan = $(".anj-plan"); motEl = $(".anj-mot button"); cad = $(".anj-cad"); svg = cad.querySelector("svg"); ecran = $(".anj-ecran");
    box.addEventListener("click", function (e) {
      var b = e.target.closest ? e.target.closest("[data-a]") : null; if (!b) return;
      var a = b.dataset.a; b.blur();                // sinon « Entrée » rappuierait sur ce bouton au lieu de valider
      if (a === "menu" || a === "accueil") accueil();
      else if (a === "melange") melanger();
      else if (a === "indice") indice();
      else if (a === "coupe") { if (enPartie()) dire(resteCoupe(), true); }
      else if (a === "jouer") commencer(numero());
      else if (a === "passees") passees();
      else if (a === "jour") commencer(+b.dataset.n);
      else if (a === "mois") carteMois(+b.dataset.n);
      else if (a === "partage") partager();
    });
    motEl.addEventListener("click", function () { if (chemin.length) valider(); });
    cad.addEventListener("pointerdown", appui); cad.addEventListener("pointermove", glisse);
    cad.addEventListener("pointerup", lache); cad.addEventListener("pointercancel", function () { glissant = false; effacerChemin(); });
    ecran.addEventListener("pointerdown", function () { if (finale) presser(); });
    window.addEventListener("resize", function () { if (box.style.display !== "none") mesurer(); });
  }

  /* ---------- mise en page et décor ---------- */
  function mesurer() {
    // la fenêtre prend toute la place libre (flex), on lit ce qu'elle a obtenu
    H = Math.max(400, box.clientHeight); W = box.clientWidth || 360;
    // une grille haute sur un petit écran : le cadran lui laisse de la place
    D = Math.round(Math.max(150, Math.min(W - 140, H * 0.4, 300, H - 106 - 26 * (g ? g.h : 6)))); cad.style.width = cad.style.height = D + "px";
    DPR = Math.min(2, window.devicePixelRatio || 1);
    fond.width = fx.width = W * DPR; fond.height = fx.height = H * DPR;
    peindreFond();
    if (g) { poserGrille(); poserLettres(); }
  }
  /* La nuit, les toits enneigés, et le beffroi dont le cadran est le jeu. */
  function peindreFond() {
    var c = fond.getContext("2d"), a = 11, i, x, gr; c.setTransform(DPR, 0, 0, DPR, 0, 0);
    function h() { a = (a * 16807) % 2147483647; return a / 2147483647; }
    gr = c.createLinearGradient(0, 0, 0, H); gr.addColorStop(0, "#0a1136"); gr.addColorStop(0.55, "#262a74"); gr.addColorStop(1, "#6a4a92"); c.fillStyle = gr; c.fillRect(0, 0, W, H);
    for (i = 0; i < 90; i++) { c.globalAlpha = 0.2 + h() * 0.6; c.fillStyle = "#fff"; c.beginPath(); c.arc(h() * W, h() * H * 0.7, 0.4 + h(), 0, 7); c.fill(); }
    c.globalAlpha = 1;
    var sol = H, cy = H - 14 - D / 2;
    [["#2c2f73", 0.3], ["#181c52", 0.2]].forEach(function (pl, k) {
      for (x = -8; x < W;) {
        var l = 34 + h() * 34, ht = H * (pl[1] * (0.65 + h() * 0.5)), y = sol - ht;
        c.fillStyle = pl[0]; c.beginPath(); c.moveTo(x, sol); c.lineTo(x, y); c.lineTo(x + l / 2, y - l * 0.45); c.lineTo(x + l, y); c.lineTo(x + l, sol); c.fill();
        c.strokeStyle = "#eef3ff"; c.lineWidth = 4; c.lineCap = "round"; c.beginPath(); c.moveTo(x - 2, y + 1); c.lineTo(x + l / 2, y - l * 0.45); c.lineTo(x + l + 2, y + 1); c.stroke();
        if (k) for (i = 0; i < 6; i++) if (h() < 0.6) { c.fillStyle = "#ffd98a"; c.fillRect(x + 7 + (i % 2) * (l - 22), y + 12 + Math.floor(i / 2) * 20, 8, 11); }
        x += l;
      }
    });
    // le beffroi
    var t = D * 0.6, haut = cy - D * 0.56;
    c.fillStyle = "#353a86"; c.fillRect(W / 2 - t, cy - D * 0.2, t * 2, H);
    c.fillStyle = "#3f4599"; c.beginPath(); c.arc(W / 2, cy, D * 0.6, 0, 7); c.fill();
    c.strokeStyle = "#eef3ff"; c.lineWidth = 7; c.lineCap = "round"; c.beginPath(); c.arc(W / 2, cy, D * 0.6, Math.PI * 1.14, Math.PI * 1.86); c.stroke();
    // la neige au sol
    c.fillStyle = "#eef3ff"; c.beginPath(); c.moveTo(0, H); c.lineTo(0, H - 12); c.quadraticCurveTo(W * 0.25, H - 24, W * 0.5, H - 10); c.quadraticCurveTo(W * 0.8, H - 2, W, H - 18); c.lineTo(W, H); c.fill();
  }

  /* ---------- la partie ---------- */
  var g = null, n = 0, partie = null, lettres = [], chemin = [], glissant = false, parTouches = false, finale = false, bilan = null, dejaFaite = false;
  function analyser(i) {
    var d = A.grilles[i - 1];
    return { b: d.b, w: d.w, h: d.h, x: d.x.split(" "), m: d.m.split(" ").map(function (s) {
      var p = s.split(","), x = +p[1], y = +p[2], v = +p[3];
      return { mot: p[0], c: p[0].split("").map(function (ch, k) { return (x + (v ? 0 : k)) + "," + (y + (v ? k : 0)); }) };
    }) };
  }
  function lettreDe(cle) { for (var i = 0; i < g.m.length; i++) { var k = g.m[i].c.indexOf(cle); if (k >= 0) return g.m[i].mot[k]; } return ""; }
  function trouve(mot) { return partie.mots.indexOf(mot) >= 0; }
  function commencer(i) {
    var s = sauve(); n = i; g = analyser(i); finale = false; bilan = null;
    dejaFaite = !!s.faites[i];
    partie = s.cours[i] || { mots: [], vues: [], bonus: [], indices: 0, offerts: 0 };
    if (i === numero()) partie.duJour = true;        // commencée le jour même : elle compte, même finie après minuit
    ecran.classList.remove("show");
    lettres = g.b.split("").map(function (c, k) { return { c: c, k: k }; }); battre();
    chemin = []; parTouches = false;
    $(".anj-haut span").textContent = "Grille du " + (i === 1 ? "1er" : i) + " janvier"; mesurer(); peindreCadran(); peindreCoupe(); dire("");
    if (P().mesure) P().mesure("partie:annee");
    demarrerNeige();
  }
  function garder() { var s = sauve(); s.cours[n] = partie; ecrire(CLE, s); }
  function battre() {                               // jamais dans l'ordre du mot qui les utilise toutes
    for (var e = 0; e < 20; e++) {
      for (var i = lettres.length - 1; i > 0; i--) { var j = Math.floor(Math.random() * (i + 1)), t = lettres[i]; lettres[i] = lettres[j]; lettres[j] = t; }
      if ((function (m) { return (m + m).indexOf(g.b) < 0; })(lettres.map(function (l) { return l.c; }).join(""))) break;
    }
  }
  function poserGrille() {
    var dispo = zoneG.getBoundingClientRect(), t = Math.floor(Math.min((dispo.width - 20) / g.w, (dispo.height - 6) / g.h, 46));
    plan.innerHTML = ""; plan.style.width = t * g.w + "px"; plan.style.height = t * g.h + "px";
    var vues = {};
    g.m.forEach(function (m) { m.c.forEach(function (c) { vues[c] = 1; }); });
    Object.keys(vues).forEach(function (cle) {
      var p = cle.split(","), d = el("div", "anj-c"); d.dataset.c = cle; d.textContent = lettreDe(cle);
      d.style.cssText = "left:" + (p[0] * t + 1.5) + "px;top:" + (p[1] * t + 1.5) + "px;width:" + (t - 3) + "px;height:" + (t - 3) + "px;font-size:" + Math.round(t * 0.56) + "px";
      plan.appendChild(d);
    });
    plan.style.opacity = ""; colorier(); $(".anj-nb").textContent = partie.mots.length + " / " + g.m.length;
  }
  function caseEl(c) { return plan.querySelector('[data-c="' + c + '"]'); }
  function colorier(nouveau) {
    g.m.forEach(function (m) {
      if (!trouve(m.mot)) return;
      m.c.forEach(function (c, k) {
        var e = caseEl(c); if (!e) return; e.classList.add("ok"); e.classList.remove("vu");
        if (nouveau === m.mot) { e.classList.remove("pop"); void e.offsetWidth; e.style.animationDelay = k * 55 + "ms"; e.classList.add("pop"); }
      });
    });
    partie.vues.forEach(function (c) { var e = caseEl(c); if (e && !e.classList.contains("ok")) e.classList.add("vu"); });
  }

  /* ---------- le cadran ---------- */
  function lieu(i) { var a = -Math.PI / 2 + i / lettres.length * Math.PI * 2, r = 0.335 * D; return [D / 2 + Math.cos(a) * r, D / 2 + Math.sin(a) * r]; }
  function poserLettres() {
    var t = Math.round(D * (lettres.length > 6 ? 0.215 : 0.23));
    lettres.forEach(function (l, i) {
      var e = l.el; if (!e) { e = l.el = el("div", "anj-l"); e.textContent = l.c; }
      var p = lieu(i); e.style.width = e.style.height = t + "px"; e.style.fontSize = Math.round(t * 0.56) + "px"; e.style.left = p[0] - t / 2 + "px"; e.style.top = p[1] - t / 2 + "px";
      if (e.parentNode !== cad) cad.appendChild(e);
    });
    Array.prototype.slice.call(cad.querySelectorAll(".anj-l")).forEach(function (e) { if (!lettres.some(function (l) { return l.el === e; })) e.remove(); });
  }
  var angle = 0;
  function peindreCadran(force) {
    var p = force != null ? force : partie.mots.length / g.m.length, t = "", i;
    var allumes = Math.floor(p * 12 + 0.001);
    for (i = 1; i <= 12; i++) { var a = i * Math.PI / 6 - Math.PI / 2, on = i <= allumes; t += '<circle cx="' + (Math.cos(a) * 92).toFixed(1) + '" cy="' + (Math.sin(a) * 92).toFixed(1) + '" r="' + (on ? 4.6 : 3) + '" fill="' + (on ? "#fff3c4" : "#8a6420") + '"/>'; }
    angle = p * 360;
    var pts = chemin.map(function (k) { var q = lieu(k); return ((q[0] / D - 0.5) * 200).toFixed(1) + "," + ((q[1] / D - 0.5) * 200).toFixed(1); });
    if (glissant && doigt && chemin.length) pts.push(((doigt[0] / D - 0.5) * 200).toFixed(1) + "," + ((doigt[1] / D - 0.5) * 200).toFixed(1));
    svg.innerHTML = '<defs><radialGradient id="anjF"><stop offset="0" stop-color="#fffdf5"/><stop offset="1" stop-color="#f3dfae"/></radialGradient><linearGradient id="anjO" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffe08a"/><stop offset="1" stop-color="#b97a1c"/></linearGradient></defs>' +
      '<circle r="100" fill="url(#anjO)"/><circle r="84" fill="url(#anjF)"/>' + t +
      '<g stroke="#2a2f66" stroke-linecap="round"><line y2="-22" stroke-width="7" transform="rotate(' + (330 + p * 30) + ')"/><line y2="-34" stroke-width="4" transform="rotate(' + angle + ')"/></g><circle r="6" fill="#b97a1c"/>' +
      (pts.length > 1 ? '<polyline points="' + pts.join(" ") + '" fill="none" stroke="#d7263d" stroke-width="9" stroke-linecap="round" stroke-linejoin="round" opacity=".85"/>' : "");
    lettres.forEach(function (l, i) { if (l.el) l.el.classList.toggle("sel", chemin.indexOf(i) >= 0); });
  }
  function peindreCoupe() {
    var k = partie.bonus.length % COUPE, plein = k / COUPE, y = 34 - plein * 26;
    $(".anj-verre span").textContent = k + " / " + COUPE;
    $(".anj-verre").setAttribute("aria-label", "Coupe : " + k + " mots bonus sur " + COUPE + " pour un indice");
    var crans = ""; for (var q = 1; q < COUPE; q++) crans += '<path d="M' + (12.6 - q * 0.6).toFixed(1) + " " + (34 - q * 5.2) + 'h5" stroke="#fff" stroke-width="1.6" opacity=".75"/>';
    $(".anj-coupe").innerHTML = '<clipPath id="anjV"><path d="M9 4 L13 32 Q22 42 31 32 L35 4Z"/></clipPath><rect x="0" y="' + y + '" width="44" height="44" fill="#ffcf4a" clip-path="url(#anjV)" opacity="' + (k ? 1 : 0) + '"/>' +
      '<path d="M9 4 L13 32 Q22 42 31 32 L35 4 M22 38 V56 M13 58 H31" fill="none" stroke="#fff" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round" opacity=".9"/>' + crans + (k > 1 ? '<circle cx="19" cy="' + (y + 6) + '" r="1.6" fill="#fff"/><circle cx="25" cy="' + (y + 11) + '" r="1.3" fill="#fff"/>' : "");
    var j = P().jetons ? P().jetons() : 0, off = offerts();
    $('[data-a="indice"] i').textContent = off || (j ? "💡" + j : "0"); $('[data-a="indice"] i').style.background = off ? "#7dff9b" : "#ffcf4a";
  }
  function resteCoupe() { var r = COUPE - partie.bonus.length % COUPE; return "Encore " + r + " mot" + (r > 1 ? "s" : "") + " hors grille pour un indice"; }
  // un indice offert par grille, puis un toutes les cinq trouvailles
  function offerts() { return Math.max(0, 1 + Math.floor(partie.bonus.length / COUPE) - partie.offerts); }

  /* ---------- saisie : glisser, toucher, taper ---------- */
  var doigt = null, premier = false;
  /* En glissant, il faut passer vraiment SUR une lettre : entre deux lettres
     éloignées, le doigt frôle celle du milieu. */
  function sous(e, portee) {
    var r = cad.getBoundingClientRect(); doigt = [e.clientX - r.left, e.clientY - r.top];
    var mieux = -1, dm = D * portee;
    lettres.forEach(function (l, i) { var p = lieu(i), d = Math.hypot(p[0] - doigt[0], p[1] - doigt[1]); if (d < dm) { dm = d; mieux = i; } });
    return mieux;
  }
  function ajouter(i) { chemin.push(i); son("correct", chemin.length - 1); vibre(8); dire(motCourant()); }
  function motCourant() { return chemin.map(function (i) { return lettres[i].c; }).join(""); }
  function appui(e) {
    if (!enPartie()) return; e.preventDefault();
    var i = sous(e, 0.15); if (i < 0) return;
    try { cad.setPointerCapture(e.pointerId); } catch (x) {}
    glissant = true; premier = false;
    if (parTouches && chemin.length) {
      var k = chemin.indexOf(i);
      if (k < 0) { ajouter(i); premier = true; } else if (k === chemin.length - 1) { chemin.pop(); dire(motCourant()); glissant = false; if (!chemin.length) parTouches = false; }
    } else { chemin = []; ajouter(i); premier = true; }
    peindreCadran(); motEl.classList.toggle("tape", parTouches && chemin.length > 2);
  }
  function glisse(e) {
    if (!glissant) return;
    var i = sous(e, 0.095);
    if (i >= 0) {
      if (chemin.indexOf(i) < 0) { ajouter(i); premier = false; parTouches = false; }
      else if (chemin.length > 1 && i === chemin[chemin.length - 2]) { chemin.pop(); dire(motCourant()); }   // revenir en arrière efface
    }
    peindreCadran();
  }
  function lache() {
    if (!glissant) return; glissant = false; doigt = null;
    if (premier) { parTouches = true; motEl.classList.toggle("tape", chemin.length > 2); peindreCadran(); return; }     // simple toucher : on attend la suite
    valider();
  }
  function effacerChemin() { chemin = []; parTouches = false; motEl.classList.remove("tape"); if (g) peindreCadran(); }
  function touche(a) {
    if (ecran && ecran.classList.contains("show")) { if (a === "enter") { if (finale) presser(); else { var b = ecran.querySelector(".btn"); if (b) b.click(); } } return; }
    if (!enPartie()) return;
    if (a === "enter") { if (chemin.length) valider(); return; }
    if (a === "back") { chemin.pop(); dire(motCourant()); peindreCadran(); return; }
    var i = lettres.map(function (l, k) { return l.c === a && chemin.indexOf(k) < 0 ? k : -1; }).filter(function (k) { return k >= 0; })[0];
    if (i == null) { son("refuse"); return; }
    parTouches = true; ajouter(i); motEl.classList.toggle("tape", chemin.length > 2); peindreCadran();
  }
  function enPartie() { return !!g && !finale && !ecran.classList.contains("show"); }

  var tDire = 0;
  function dire(t, message) {
    clearTimeout(tDire); motEl.className = message ? "dit" : ""; motEl.textContent = t;
    if (message) tDire = setTimeout(function () { motEl.className = ""; motEl.textContent = ""; }, 1700);
  }
  function valider() {
    var m = motCourant(); effacerChemin();
    if (m.length < 3) { dire(m.length === 2 ? "Trois lettres au moins" : "", m.length === 2); return; }
    var dans = g.m.filter(function (x) { return x.mot === m; })[0];
    if (dans && !trouve(m)) return poser(m);
    if (dans) {
      dans.c.forEach(function (c) { var e = caseEl(c); e.classList.remove("pop", "deja"); void e.offsetWidth; e.style.animationDelay = "0ms"; e.classList.add("deja"); });
      dire("Déjà dans la grille", true); return;
    }
    if (g.x.indexOf(m) >= 0) {
      if (partie.bonus.indexOf(m) >= 0) { dire("Déjà dans la coupe", true); return; }
      partie.bonus.push(m); garder(); peindreCoupe(); son("indice"); vibre(15);
      var vr = $(".anj-verre"); vr.classList.remove("pop"); void vr.offsetWidth; vr.classList.add("pop");
      var r = $(".anj-coupe").getBoundingClientRect(), o = box.getBoundingClientRect();
      if (ciel) ciel.exploser(r.left - o.left + r.width / 2, r.top - o.top - 12, 30, "boule", ["#ffcf4a", "#fff3c4"]);
      dire(partie.bonus.length % COUPE ? m + " : bonus, " + partie.bonus.length % COUPE + " sur " + COUPE : "Coupe pleine : 1 indice offert 💡", true); return;
    }
    motEl.textContent = m; motEl.className = "non"; clearTimeout(tDire); tDire = setTimeout(function () { motEl.className = ""; motEl.textContent = ""; }, 700); son("refuse");
  }
  function poser(m) {
    partie.mots.push(m); completer(); garder(); colorier(m); peindreCadran(); $(".anj-nb").textContent = partie.mots.length + " / " + g.m.length;
    var tout = m.length === g.b.length; son(tout ? "badge" : "cloche"); vibre(tout ? [20, 30, 40] : 20);
    dire(tout ? m + " : toutes les lettres !" : ["Bien vu !", "Joli !", "Bravo !", "Et un de plus !"][partie.mots.length % 4], true);
    if (ciel) g.m.filter(function (x) { return x.mot === m; })[0].c.forEach(function (c, k, l) {
      if (!tout && k !== Math.floor(l.length / 2)) return;
      var r = caseEl(c).getBoundingClientRect(), o = box.getBoundingClientRect();
      ciel.plusTard(k * (tout ? 0.09 : 0), function () { ciel.exploser(r.left - o.left + r.width / 2, r.top - o.top + r.height / 2, tout ? 46 : 60); });
    });
    if (partie.mots.length === g.m.length) sonnerMinuit();
  }
  /* Un mot dont toutes les lettres sont visibles, par croisement ou par
     indice, est trouvé. */
  function visibles() { var v = {}; partie.vues.forEach(function (c) { v[c] = 1; }); g.m.forEach(function (m) { if (trouve(m.mot)) m.c.forEach(function (c) { v[c] = 1; }); }); return v; }
  function completer() {
    var change = true;
    while (change) { change = false; var v = visibles(); g.m.forEach(function (m) { if (!trouve(m.mot) && m.c.every(function (c) { return v[c]; })) { partie.mots.push(m.mot); change = true; } }); }
  }
  function melanger() { if (!enPartie()) return; effacerChemin(); battre(); poserLettres(); peindreCadran(); son("touche"); }
  function indice() {
    if (!enPartie()) return;
    if (offerts() > 0) partie.offerts++;
    else if (!(P().depenserJeton && P().depenserJeton())) { dire(resteCoupe(), true); return; }
    effacerChemin();
    // la première lettre cachée du mot le plus court : assez pour repartir
    var v = visibles(), m = g.m.filter(function (x) { return !trouve(x.mot); }).sort(function (a, b) { return a.mot.length - b.mot.length; })[0];
    var c = m.c.filter(function (x) { return !v[x]; })[0], avant = partie.mots.slice();
    partie.vues.push(c); partie.indices++; completer(); garder(); colorier(); peindreCoupe(); peindreCadran();
    $(".anj-nb").textContent = partie.mots.length + " / " + g.m.length;
    var e = caseEl(c); e.style.animationDelay = "0ms"; e.classList.add("pop"); son("indice");
    if (partie.mots.length === g.m.length && avant.length < g.m.length) sonnerMinuit();
  }

  /* ---------- minuit ---------- */
  function etoiles() { return partie.indices === 0 ? 3 : partie.indices <= 2 ? 2 : 1; }
  var tFin = [];
  function sonnerMinuit() {
    finale = true; var s = sauve(), duJour = !!partie.duJour && !s.faites[n], date = A.debut.slice(0, 8) + pad(n), et = etoiles();
    bilan = { n: n, et: et, duJour: duJour, mois: 0, bonus: partie.bonus.length, indices: partie.indices, xp: 0 };
    if (duJour) {
      s.faites[n] = et; bilan.mois = nbFaites(s) <= 12 ? nbFaites(s) : 0; delete s.cours[n]; ecrire(CLE, s);
      bilan.xp = 20 + et * 10;
      var Pr = window.Profile;
      if (Pr && Pr.ajouterXp) Pr.ajouterXp(bilan.xp, "annee");
      // classement du jour : les étoiles d'abord, puis les mots bonus
      if (Pr && Pr.submitDaily) Pr.submitDaily({ game: "annee", day: date, tries: et * 1000 + Math.min(999, bilan.bonus), won: true });
      if (Pr && Pr.anneeDone) Pr.anneeDone({ jour: date, etoiles: et, total: nbFaites(s), parfaites: Object.keys(s.faites).filter(function (k) { return s.faites[k] === 3; }).length });
      if (P().jetonDuJour) P().jetonDuJour("annee", date);
      if (P().mesure) P().mesure("gagne:annee");
    } else { delete s.cours[n]; ecrire(CLE, s); }
    ecran.innerHTML = ""; ecran.style.background = "transparent"; ecran.classList.add("show");      // capte le toucher qui passe la scène
    var pas = CALME ? 60 : 260, i;
    tFin = [];
    for (i = 1; i <= 12; i++) (function (i) { tFin.push(setTimeout(function () { son("cloche", i); peindreCadran(i / 12); dire(i < 12 ? String(i) : "Bonne année !", true); }, 500 + i * pas)); })(i);
    tFin.push(setTimeout(bouquet, 500 + 12 * pas));
    tFin.push(setTimeout(ecranFin, 500 + 12 * pas + (CALME ? 300 : 2300)));
  }
  function bouquet() {
    if (!ciel) return;
    plan.style.transition = "opacity .5s"; plan.style.opacity = 0.12;      // la grille s'efface derrière « 2027 »
    ciel.ecrire(A.annee, W / 2, H * 0.22, Math.min(W * 0.7, 300)); son("boum", 3);
    for (var k = 0; k < 7; k++) (function (k) { ciel.plusTard(0.25 + k * 0.24, function () { ciel.exploser(W * (0.12 + Math.random() * 0.76), H * (0.08 + Math.random() * 0.45), 60 + Math.random() * 40); son("boum", 1 + k % 3); }); })(k);
  }
  function presser() { tFin.forEach(clearTimeout); tFin = []; ecranFin(); }
  function etHTML(k) { return '<div class="anj-et" role="img" aria-label="' + k + ' étoile' + (k > 1 ? "s" : "") + ' sur 3">' + [1, 2, 3].map(function (i) { return i <= k ? "⭐" : "<i>⭐</i>"; }).join("") + "</div>"; }
  function carte(i) { var m = A.mois[i]; return '<div class="anj-carte"><div class="e">' + m.e + '</div><b>' + m.n + " " + A.annee + "</b><p>" + m.v + "</p></div>"; }
  function montrer(h) { ecran.style.background = ""; ecran.innerHTML = h; ecran.classList.add("show"); ecran.scrollTop = 0; }
  function ecranFin() {
    if (!bilan) return; finale = false; peindreCadran(1); var t = nbFaites(), h = "";
    if (bilan.duJour && bilan.mois) h += '<h3>' + (bilan.mois === 12 ? "L'année est complète !" : A.mois[bilan.mois - 1].n + " s'allume") + "</h3>" + carte(bilan.mois - 1);
    else h += "<h3>Minuit sonne !</h3>";
    h += etHTML(bilan.et) + "<p>" + (bilan.indices ? bilan.indices + " indice" + (bilan.indices > 1 ? "s" : "") : "Sans aucun indice") + " · " + bilan.bonus + " mot" + (bilan.bonus > 1 ? "s" : "") + " bonus" + (bilan.xp ? " · +" + bilan.xp + " XP" : "") + "</p>";
    h += "<p>" + (!bilan.duJour ? "Grille rejouée pour le plaisir : elle n'allume pas de mois."
      : dernier() ? (t < 12 ? "C'était la dernière grille de janvier : " + t + " mois allumé" + (t > 1 ? "s" : "") + " sur 12." : "C'était la dernière grille de janvier. À l'année prochaine !")
      : t < 12 ? "Encore " + (12 - t) + " grille" + (12 - t > 1 ? "s" : "") + " pour compléter l'année. La prochaine arrive demain." : "Une nouvelle grille t'attend chaque jour jusqu'au 31 janvier.") + "</p>";
    montrer(h + '<button class="btn" data-a="accueil">Voir mon année</button>' + (bilan.duJour ? '<button class="btn ghost" data-a="partage">📤 Souhaiter la bonne année</button>' : ""));
  }
  function partager() {
    if (P().partager) P().partager("🕛 Mot en Six — Bonne année " + A.annee + "\nGrille du " + bilan.n + " janvier : " + "⭐".repeat(bilan.et) +
      (bilan.mois ? "\n" + A.mois[bilan.mois - 1].e + " " + A.mois[bilan.mois - 1].v : "") + "\nÀ toi de faire sonner minuit :\n" + (P().lienPartage ? P().lienPartage("?mode=annee&src=partannee") : ""));
  }

  /* ---------- accueil : l'année à allumer ---------- */
  function accueil() {
    if (finale) return; effacerChemin();
    var s = sauve(), t = nbFaites(s), i = numero(), faite = !!s.faites[i], c = s.cours[i];
    montrer("<h3>🕛 Bonne année</h3><p>Relie les lettres de l'horloge pour remplir la grille et faire sonner minuit. Sans chrono, à ton rythme.</p><p>Les autres mots valables remplissent la coupe : " + COUPE + " mots, un indice offert.</p>" +
      '<div class="anj-an">' + A.mois.map(function (m, k) { return k < t ? '<button class="anj-m on" data-a="mois" data-n="' + k + '"><b>' + m.e + "</b>" + m.n + "</button>" : '<div class="anj-m"><b>' + m.e + "</b>" + m.n + "</div>"; }).join("") + "</div>" +
      "<p>" + (t >= 12 ? "Ton année " + A.annee + " est complète !" : t ? t + " mois allumé" + (t > 1 ? "s" : "") + " sur 12 : touche-les pour relire leur vœu." : "Chaque grille du jour allume un mois et son vœu. Douze en janvier, et l'année est complète.") + "</p>" +
      (faite ? "<p>✓ Grille du jour terminée. " + (dernier() ? "C'était la dernière de janvier." : "La prochaine arrive demain.") + "</p>" : '<button class="btn" data-a="jouer">' + (c && (c.mots.length || c.bonus.length) ? "Reprendre la grille du jour" : "Grille du jour") + "</button>") +
      (i > 1 || faite ? '<button class="btn ghost" data-a="passees">Rejouer une grille</button>' : ""));
  }
  function passees() {
    var s = sauve(), h = ""; for (var i = 1; i <= numero(); i++) if (i < numero() || s.faites[i]) h += '<button class="' + (s.faites[i] ? "on" : "") + '" data-a="jour" data-n="' + i + '" aria-label="Grille du ' + i + ' janvier">' + i + "</button>";
    montrer("<h3>Rejouer une grille</h3><p>Pour le plaisir : seule la grille du jour allume un mois.</p><div class=\"anj-jours\">" + h + '</div><button class="btn ghost" data-a="accueil">Retour</button>');
  }
  function carteMois(k) { montrer(carte(k) + '<button class="btn" data-a="accueil">Retour</button>'); }

  /* ---------- la neige et les étincelles ---------- */
  var ciel = null, neige = [], raf = 0;
  function demarrerNeige() {
    if (!ciel && window.Feux) ciel = Feux.moteur();
    if (raf) return;
    neige = []; for (var i = 0; i < (CALME ? 0 : 34); i++) neige.push({ x: Math.random() * W, y: Math.random() * H, v: 14 + Math.random() * 24, r: 0.8 + Math.random() * 1.7, p: Math.random() * 6 });
    var c = fx.getContext("2d"), d = 0, tr = document.createElement("canvas"), tc = tr.getContext("2d");
    raf = requestAnimationFrame(function tour(m) {
      if (box.style.display === "none") { raf = 0; return; }
      var dt = d ? Math.min(0.05, (m - d) / 1000) : 0.016; d = m;
      if (tr.width !== W || tr.height !== H) { tr.width = W; tr.height = H; }
      c.setTransform(DPR, 0, 0, DPR, 0, 0); c.clearRect(0, 0, W, H); c.fillStyle = "rgba(255,255,255,.75)";
      neige.forEach(function (f) { f.y += f.v * dt; f.x += Math.sin(m / 900 + f.p) * 0.25; if (f.y > H) { f.y = -4; f.x = Math.random() * W; } c.beginPath(); c.arc(f.x, f.y, f.r, 0, 7); c.fill(); });
      if (ciel) { ciel.avancer(dt); ciel.tracer(tc, W, H, dt); c.drawImage(tr, 0, 0); }
      raf = requestAnimationFrame(tour);
    });
  }

  function son(x, i) { if (P().son) P().son(x, i); }
  function vibre(ms) { if (P().vibrate) P().vibrate(ms); }

  /* ---------- ouverture et arrêt ---------- */
  function clavier(oui) { var k = document.getElementById("keyboard"), h = document.getElementById("hud"); if (k) k.style.display = oui ? "" : "none"; if (h) h.style.display = oui ? "" : "none"; }
  function ouvrir() {
    construire(); clavier(false); box.style.display = "flex";
    var i = numero(); g = analyser(i); n = i; partie = sauve().cours[i] || { mots: [], vues: [], bonus: [], indices: 0, offerts: 0 };
    lettres = g.b.split("").map(function (c, k) { return { c: c, k: k }; }); battre(); finale = false; chemin = [];
    mesurer(); peindreCadran(); peindreCoupe(); demarrerNeige(); accueil();
  }
  function arreter() {
    tFin.forEach(clearTimeout); tFin = []; finale = false;
    if (box && box.style.display !== "none") { box.style.display = "none"; clavier(true); }
  }

  window.BonneAnnee = {
    actif: actif, ouvrir: ouvrir, arreter: arreter, touche: touche,
    get enJeu() { return enPartie(); },
    faitAujourdhui: function () { return !!sauve().faites[numero()]; },
    mois: function () { return Math.min(12, nbFaites()); },
    get etat() { return { n: n, mots: partie && partie.mots, total: g && g.m.length, bonus: partie && partie.bonus, indices: partie && partie.indices, finale: finale }; }
  };
})();
