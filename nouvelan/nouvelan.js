/* Mot en Six — Bonne année
 *
 * Se superpose à Noël : le décor de Noël reste, des feux d'artifice discrets
 * éclatent derrière la grille, le mode Feu d'artifice rejoint le menu, et le
 * 1er janvier un cadeau de jetons d'indice attend chaque joueur.
 *
 * Tout s'allume à minuit pile, même si le jeu est resté ouvert.
 *
 * Le cadeau : chaque jeton a sa clé (« cadeau:an-2027:1 »…) dans le registre
 * des jetons, qui se synchronise entre appareils : il ne peut pas être reçu
 * deux fois. Il se récupère le jour dit, jusqu'à minuit.
 * Données : dico/motus-nouvelan.js. Explosions : nouvelan/feux.js.
 */
(function () {
  "use strict";
  var N = window.MOTUS_NOUVELAN;
  if (!N) return;
  var P = function () { return window.MotusPont || {}; };
  var CLE = "an-" + N.annee, JETONS = N.cadeau.jetons;
  function pad(n) { return (n < 10 ? "0" : "") + n; }
  function jour() { var d = new Date(); return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate()); }
  function actif() { var j = jour(); return j >= N.debut && j <= N.fin; }
  function lire(k, d) { try { var v = JSON.parse(localStorage.getItem(k)); return v == null ? d : v; } catch (x) { return d; } }
  function ecrire(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (x) {} }

  /* ---------- le cadeau ---------- */
  function recus() { return P().jetonsRecus ? P().jetonsRecus(CLE, JETONS) : 0; }
  // « attend » : à récupérer aujourd'hui ; « recu » ; « non » : ce n'est pas le jour
  function etatCadeau() { return recus() >= JETONS ? "recu" : jour() === N.cadeau.jour ? "attend" : "non"; }
  function recuperer() {
    if (etatCadeau() !== "attend" || !P().jetonsCadeau) return 0;
    var n = P().jetonsCadeau(CLE, JETONS);
    if (n && window.Profile && Profile.bonneAnnee) Profile.bonneAnnee();
    if (n && P().mesure) P().mesure("bq:nouvelan");
    maj();
    return n;
  }

  /* ---------- la fenêtre du cadeau ---------- */
  var CSS = [
    "#anOverlay{overflow:hidden;} #anOverlay canvas{position:absolute;inset:0;width:100%;height:100%;pointer-events:none;}",
    "#anOverlay .modal{position:relative;text-align:center;max-width:380px;box-shadow:0 0 0 2px #ffcf4a,0 0 60px rgba(255,207,74,.25);}",
    ".an-an{font-size:58px;line-height:1.05;font-weight:900;letter-spacing:3px;margin:2px 0 6px;background:linear-gradient(180deg,#fff3c4,#ffcf4a 55%,#f09a2a);-webkit-background-clip:text;background-clip:text;color:transparent;}",
    ".an-cadeau{display:flex;align-items:center;justify-content:center;gap:10px;margin:14px 0;padding:12px;border-radius:14px;background:var(--cell);box-shadow:inset 0 0 0 1.5px var(--cell-edge);font-size:19px;font-weight:800;}",
    ".an-cadeau .e{font-size:32px;}",
    "#anCiel{position:fixed;inset:0;width:100%;height:100%;z-index:-1;pointer-events:none;opacity:.6;}",
    ":root[data-theme=\"light\"] #anCiel,:root[data-theme=\"light-a\"] #anCiel{display:none;}"
  ].join("\n");
  function style() { if (document.getElementById("anStyle")) return; var s = document.createElement("style"); s.id = "anStyle"; s.textContent = CSS; document.head.appendChild(s); }
  var ov = null, anim = 0;
  function construire() {
    if (ov) return;
    style();
    ov = document.createElement("div"); ov.className = "overlay"; ov.id = "anOverlay";
    ov.innerHTML = '<canvas aria-hidden="true"></canvas><div class="modal" role="dialog" aria-label="Bonne année"><button class="close-x" aria-label="Fermer">&times;</button><div id="anCorps"></div></div>';
    document.body.appendChild(ov);
    ov.querySelector(".close-x").addEventListener("click", fermer);
    ov.addEventListener("click", function (e) { if (e.target === ov) fermer(); });
  }
  function fermer() { if (ov) ov.classList.remove("open"); cancelAnimationFrame(anim); }
  function rendre(gagnes) {
    var e = etatCadeau(), c = ov.querySelector("#anCorps"), h = '<h2 style="margin-bottom:0">🎆 Bonne année !</h2><div class="an-an">' + N.annee + '</div>';
    if (gagnes != null) {
      h += '<div class="an-cadeau"><span class="e">💡</span>+' + gagnes + ' jetons d\'indice</div>';
      if (e === "attend") h += '<p class="sub">Ta réserve est pleine. Dépense quelques jetons et reviens avant minuit pour les ' + (JETONS - recus()) + ' restants.</p>';
      else h += '<p class="sub">Ils sont dans ta réserve. Une très belle année de mots à toi !</p>';
      h += '<button class="btn" data-an="feux">🎆 Tirer mon feu d\'artifice</button><button class="btn ghost" data-an="fermer">Continuer</button>';
    } else if (e === "attend") {
      h += '<p class="sub">Merci d\'avoir joué à Mot en Six. Pour bien commencer l\'année, voici un cadeau :</p>' +
           '<div class="an-cadeau"><span class="e">🎁</span>' + (JETONS - recus()) + ' jetons d\'indice</div>' +
           '<button class="btn" data-an="prendre">Récupérer mon cadeau</button><p class="sub" style="margin:10px 0 0">À récupérer aujourd\'hui, jusqu\'à minuit.</p>';
    } else {
      h += '<p class="sub">' + (e === "recu" ? "Ton cadeau est déjà dans ta réserve 💡" : "Le cadeau se récupérait le 1er janvier.") + '</p><button class="btn" data-an="feux">🎆 Tirer mon feu d\'artifice</button>';
    }
    c.innerHTML = h;
    c.querySelectorAll("[data-an]").forEach(function (b) {
      b.addEventListener("click", function () {
        var a = b.dataset.an;
        if (a === "prendre") { b.disabled = true; var n = recuperer(); if (P().son) P().son(n ? "badge" : "refuse"); rendre(n); salve(); }
        else { fermer(); if (a === "feux" && P().jouerMode) P().jouerMode("feux"); }
      });
    });
  }
  /* des explosions derrière la fenêtre, tant qu'elle est ouverte */
  var ciel = null, salves = 0;
  function salve() { salves = 7; }
  function animer() {
    if (!window.Feux) return;
    var cv = ov.querySelector("canvas"), c = cv.getContext("2d"), W = cv.width = innerWidth, H = cv.height = innerHeight, d = performance.now(), prochain = 0;
    ciel = Feux.moteur(); cancelAnimationFrame(anim); salves = 3;
    (function tour(m) {
      if (!ov.classList.contains("open")) return;
      var dt = Math.min(0.05, Math.max(0, ((m || d) - d) / 1000)); d = m || d; prochain -= dt;
      if (prochain <= 0) { ciel.exploser(W * (0.08 + Math.random() * 0.84), H * (Math.random() < 0.6 ? 0.06 + Math.random() * 0.2 : 0.75 + Math.random() * 0.2), 50 + Math.random() * 50); if (salves > 0) salves--; prochain = salves > 0 ? 0.16 : 0.9; }
      ciel.avancer(dt); ciel.tracer(c, W, H, dt);
      anim = requestAnimationFrame(tour);
    })();
  }
  function ouvrir() {
    if (!actif()) return;
    construire(); if (P().fermerTout) P().fermerTout();
    ecrire("motus.an.vu", N.annee); rendre(); ov.classList.add("open"); animer();
  }

  /* ---------- feux discrets derrière la grille ---------- */
  var CALME = !!(window.matchMedia && matchMedia("(prefers-reduced-motion: reduce)").matches);
  var fond = null, minuterie = 0;
  function cielVoulu() { return actif() && lire("motus.anCiel", true) !== false; }
  function appliquerCiel() {
    var on = cielVoulu() && !CALME && !!window.Feux;
    if (on && !fond) {
      style(); fond = document.createElement("canvas"); fond.id = "anCiel"; fond.setAttribute("aria-hidden", "true"); document.body.appendChild(fond);   // après le décor de Noël, donc par-dessus son ciel
      var c = fond.getContext("2d"), m = Feux.moteur(), moi = fond;
      (function attendre() {
        clearTimeout(minuterie);
        minuterie = setTimeout(function () {
          if (fond !== moi) return;
          // rien pendant un spectacle, page cachée ou thème clair : pas de calcul inutile
          if (document.hidden || Feux.enJeu || getComputedStyle(moi).display === "none") return attendre();
          var W = moi.width = innerWidth, H = moi.height = innerHeight, d = 0;
          m.exploser(W * (0.08 + Math.random() * 0.84), H * (0.05 + Math.random() * 0.2), Math.min(W * 0.3, 80 + Math.random() * 60));
          requestAnimationFrame(function tour(x) {
            if (fond !== moi) return;
            var dt = d ? Math.min(0.05, (x - d) / 1000) : 0.016; d = x; m.avancer(dt); m.tracer(c, W, H, dt);
            if (m.nombre) requestAnimationFrame(tour); else { c.clearRect(0, 0, W, H); attendre(); }
          });
        }, 2500 + Math.random() * 3500);
      })();
    } else if (!on && fond) { fond.remove(); fond = null; clearTimeout(minuterie); }
  }

  /* ---------- menu, minuit, premier passage ---------- */
  function $(id) { return document.getElementById(id); }
  function maj() {
    var on = actif(), e = etatCadeau();
    // « Bonne année » (nouvelan/annee.js) dure tout janvier, le reste s'arrête le 6
    var jeu = window.BonneAnnee, long = !!(jeu && jeu.actif());
    [["anSection", on || long], ["nouvAn", on], ["nouvAnnee", long], ["modeFeux", on], ["anThemeBtn", on], ["modeAnnee", long]].forEach(function (c) { var x = $(c[0]); if (x) x.style.display = c[1] ? "" : "none"; });
    if ($("anFin")) $("anFin").textContent = long ? "jusqu'au 31 janvier" : "jusqu'au 6 janvier";
    if (jeu && $("modeAnnee")) {
      $("modeAnnee").classList.toggle("fait", jeu.faitAujourdhui());
      $("modeAnneeSub").textContent = jeu.faitAujourdhui() ? "Faite ✓ · " + jeu.mois() + " mois sur 12" : jeu.mois() ? "Grille du jour · " + jeu.mois() + " mois sur 12" : "Fais sonner minuit";
    }
    var b = $("anCadeau");
    if (b) {
      b.style.display = on && e !== "non" ? "" : "none"; b.classList.toggle("fait", e === "recu");
      $("anCadeauSub").textContent = e === "recu" ? JETONS + " jetons reçus ✓" : JETONS + " jetons, aujourd'hui seulement";
    }
    var f = $("modeFeux");
    if (f && window.Feux) { f.classList.toggle("fait", Feux.faitAujourdhui()); $("modeFeuxSub").textContent = Feux.faitAujourdhui() ? "Spectacle du jour fait ✓" : "Ton spectacle du jour t'attend"; }
    var t = $("anThemeBtn"); if (t) t.textContent = cielVoulu() ? "🎆 Feux en fond : activés" : "🎆 Feux en fond : désactivés";
    appliquerCiel();
  }
  var prevenu = false;
  /* Le cadeau s'ouvre tout seul une fois — jamais par-dessus une partie en
     cours ou une autre fenêtre : dans ce cas un message prévient, et la
     fenêtre s'ouvre dès que le joueur est libre. */
  function proposer() {
    if (!actif() || etatCadeau() !== "attend" || lire("motus.an.vu", "") === N.annee || document.hidden) return;
    if (P().occupe && P().occupe()) {
      if (!prevenu && P().toast) { prevenu = true; P().toast("🎆 Bonne année ! Un cadeau t'attend dans le menu des modes", 4200); }
      return;
    }
    ouvrir();
  }
  var vu = "";
  function battre() {
    var j = jour();
    if (j !== vu) { vu = j; maj(); if (P().evenementsMaj) P().evenementsMaj(); }
    proposer();
  }
  function demarrer() {
    var b = $("anCadeau"); if (b) b.addEventListener("click", ouvrir);
    var t = $("anThemeBtn"); if (t) t.addEventListener("click", function () { ecrire("motus.anCiel", !cielVoulu()); maj(); });
    vu = jour(); maj();
    // le temps que la synchronisation dise si le cadeau a déjà été pris ailleurs
    setTimeout(function () { battre(); setInterval(battre, 4000); }, 2600);
    document.addEventListener("visibilitychange", function () { if (!document.hidden) battre(); });
  }

  window.NouvelAn = { actif: actif, etatCadeau: etatCadeau, recuperer: recuperer, ouvrir: ouvrir, fermer: fermer, maj: maj, demarrer: demarrer };
})();
