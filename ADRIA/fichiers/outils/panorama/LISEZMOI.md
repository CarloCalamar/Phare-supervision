# Les images du décor « Panorama »

`web/panorama/*.webp` (43 images, 2400 × 756) : une par moment de la journée et par sorte de ciel. Phare ne calcule rien, il
affiche celle du moment (`web/bonjour.js`, `photoDe`).

Pour les refaire, depuis un autre paysage par exemple :

1. poser l'image de départ (`modele2.webp`, 1847 × 852) à côté de `panorama.html` ;
2. `python3 atelier.py . rendu` : sert la page sur le port 18080 et reçoit les images ;
3. ouvrir `panorama.html` dans Chrome ou Edge, puis dans la console : `await pret2; serie()` (deux minutes) ;
4. copier `rendu/*.webp` dans `web/panorama/`.

Les repères (horizon, phare, moulin, soleil, texte à effacer) sont en tête de `panorama.js` et `panorama-scenes.js` : ils sont
propres à cette image. L'image de départ n'est pas dans le dépôt.