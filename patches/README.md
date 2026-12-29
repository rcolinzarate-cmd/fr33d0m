# fr33d0m patches

Los `.patch` aquí se aplican en **orden alfabético** sobre `upstream/` antes del build (ver `.github/workflows/build.yml`, step "Apply fr33d0m patches").

## Convención de nombres

```
00_<area>.patch           # Fase 2 — Rebrand (strings, colores, logo)
10_<area>.patch           # Fase 3 — Trust cache auto-whitelist
20_<area>.patch           # Fase 3 — iDownload default ON
30_<area>.sh / .patch     # Fase 4 — Bootstrap inject (tweaks pre-included)
```

El prefijo numérico fija el orden; el nombre del área describe qué toca.

## Estado actual (Fase 1 — vacío)

En Fase 1 no hay patches. El workflow debe producir un `.ipa` **idéntico a Dopamine 3.0.12** para validar que el pipeline funciona antes de introducir cambios.

## Próximos patches (planeados, aún no escritos)

- `00_rebrand_strings.patch` — Strings en `upstream/Application/*.lproj/*.strings`: "Dopamine" → "fr33d0m"
- `00_rebrand_colors.patch` — Paleta en asset catalogs
- `00_rebrand_icon.patch` — Icono de app (SVG custom)
- `10_auto_trustcache.patch` — Hook en `BaseBin/launchdhook` para auto-whitelist de bundle IDs `com.rcolinzarate.*`
- `20_idownload_default.patch` — Flip `<Disabled>true→false</Disabled>` en `com.opa334.Dopamine.idownloadd.plist`
- `30_bootstrap_inject_tweaks.sh` — Script (no patch) que baja el .deb de SISEOS y lo inyecta en los bootstraps descargados por `download_bootstraps.sh`

## Riesgo abierto de Fase 4

Dopamine verifica la integridad del bootstrap tarball al jailbreakear. Para que `30_bootstrap_inject_tweaks.sh` funcione, hay que resolver antes:

1. **Opción A — Patchear el verificador**: localizar el check de hash en `BaseBin/libjailbreak` o `BaseBin/dopamine` y modificarlo para aceptar nuestro tarball modificado. Riesgo: romper otras invariantes del jailbreak.
2. **Opción B — Re-firmar el tarball**: generar una nueva firma válida que Dopamine acepte. Requiere entender el formato de firma.
3. **Opción C — Build del bootstrap desde fuentes**: en vez de modificar el oficial, construir uno propio. Mucho más trabajo pero limpio.

Hasta no elegir ruta, el step `[C] Inject custom tweaks into bootstrap` del workflow está `if: false`.
