/* Événement Bonne année — se superpose à Noël (qui finit le même jour).
   debut / fin : le mode Feu d'artifice et les feux en fond, dates incluses.
                 Tout s'allume à minuit, heure de l'appareil, même jeu ouvert.
   cadeau      : jetons d'indice offerts, à récupérer le jour « jour »
                 seulement (jusqu'à minuit), une fois par compte.
   feux        : le mode Feu d'artifice — score pour le jeton d'indice du
                 jour, et mots des fusées (3 à 8 lettres, A à Z seulement).
   brulees     : places des lettres qu'on peut cacher dans un mot sans qu'un
                 autre mot du dictionnaire convienne (M?CHE : MECHE ou MACHE).
   Pour l'an prochain : changer les trois dates et « annee ». */
window.MOTUS_NOUVELAN = {
  "annee": "2027",
  "debut": "2027-01-01",
  "fin": "2027-01-06",
  "cadeau": { "jour": "2027-01-01", "jetons": 50 },
  "feux": {
    "seuilJeton": 1500,
    "mots": ["FEU", "BAL", "VIN", "ROI", "AIR", "CRI", "FIN", "OUI", "SON", "NEZ", "AMI", "JEU",
             "BISE", "FETE", "JOIE", "NUIT", "VOEU", "ROSE", "BLEU", "VERT", "PONT", "QUAI", "CIEL", "LUNE", "PLUS", "ZERO", "HUIT",
             "AMOUR", "MAGIE", "FUSEE", "MECHE", "DANSE", "VERRE", "REPAS", "HIVER", "COEUR", "FOULE", "CHANT", "LUEUR", "ECLAT", "BRUIT", "REVES",
             "MINUIT", "PETARD", "ETOILE", "SOIREE", "SOURIS", "AMITIE", "BOUGIE", "COMETE", "DECOMPTE", "JANVIER", "FLAMME", "BAISER",
             "BOUQUET", "LUMIERE", "MUSIQUE", "BONHEUR", "CHANSON", "SOUHAIT", "FAMILLE", "ANNEES", "TONNERRE", "FANFARE", "GALETTE",
             "COULEURS", "PAILLETE", "SURPRISE", "HORLOGE", "CONFETTI", "NOUVELLE", "PROMESSE", "EXPLOSER", "FESTIVAL", "COTILLON"],
    "brulees": {"AMOUR":[2,3,4], "MAGIE":[4], "FUSEE":[1], "MECHE":[2,3], "VERRE":[1,2], "REPAS":[4], "HIVER":[2,3,4], "COEUR":[1,2,3,4], "CHANT":[1,2], "LUEUR":[2,3,4], "ECLAT":[1,4], "BRUIT":[1,3], "MINUIT":[1,2,4,5], "PETARD":[3,4,5], "ETOILE":[1,2,3,4], "SOIREE":[2,3,4,5], "SOURIS":[2], "AMITIE":[1,4,5], "BOUGIE":[1,3,5], "COMETE":[1,2,4,5], "DECOMPTE":[1,2,3,4,5,6], "JANVIER":[1,2,4,5,6], "FLAMME":[1,3,5], "BAISER":[2,3,4], "BOUQUET":[1,3,4,5,6], "LUMIERE":[1,2,3,4,5,6], "MUSIQUE":[1,3,4,5], "BONHEUR":[1,2,3,4,5,6], "CHANSON":[2,3,4,5,6], "SOUHAIT":[1,2,4,5,6], "FAMILLE":[1,2,3,4,5,6], "ANNEES":[3,4,5], "TONNERRE":[1,2,3,4,5,6,7], "FANFARE":[1,2,3,4,5,6], "GALETTE":[1,3,4,6], "COULEURS":[1,4,5,6,7], "PAILLETE":[1,2,3,4,6], "SURPRISE":[1,2,3,4,5,7], "HORLOGE":[1,2,3,4,5,6], "CONFETTI":[1,2,4,5,6,7], "NOUVELLE":[1,2,3,4,5,6,7], "PROMESSE":[1,2,5,6,7], "EXPLOSER":[1,2,3,4,6], "FESTIVAL":[1,2,3,4,5,6,7], "COTILLON":[1,2,3,4,5,6,7]}
  }
};
