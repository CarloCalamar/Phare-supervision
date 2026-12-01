@echo off
chcp 65001 >nul
rem Phare en démonstration : une organisation et un parc inventés (Association Horizon) ; rien n'est sondé hors de ce poste.
rem Ses données vivent à part, dans le dossier donnees-demo (le supprimer remet la démonstration à neuf).
where pwsh >nul 2>nul
if errorlevel 1 goto sanspwsh
if not exist "%~dp0Phare.ps1" goto pasextrait
echo.
echo  Phare en démonstration : la page s'ouvre dans le navigateur.
echo  Au bout d'une minute, un serveur tombe ; au bout de dix, un site entier. Mode télé : bouton en bas à gauche.
echo  Fermez cette fenêtre pour arrêter.
echo.
pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Phare.ps1" -Demo -Ouvrir
pause
exit /b

:sanspwsh
echo.
echo  Phare a besoin de PowerShell 7, absent de ce poste.
echo  Pour l'installer, dans une invite de commandes : winget install Microsoft.PowerShell
echo  ou depuis https://aka.ms/powershell-release?tag=stable - puis relancez ce fichier.
echo.
pause
exit /b 1

:pasextrait
echo.
echo  Phare.ps1 est introuvable à côté de ce fichier : il a sans doute été lancé depuis l'intérieur du ZIP.
echo  Clic droit sur le ZIP, « Extraire tout... », puis relancez ce fichier depuis le dossier extrait.
echo.
pause
exit /b 1