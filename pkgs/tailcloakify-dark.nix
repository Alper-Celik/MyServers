# Tailcloakify (Keycloakify login/email theme) with a dark-mode stylesheet
# appended to its compiled CSS. The upstream jar has no dark mode;
# `tailcloakify-dark.gen.py` derives `@media (prefers-color-scheme: dark)`
# overrides from the jar's own compiled CSS at build time (light mode is
# untouched), and this wrapper appends them to the theme's `KcPage-*.css` so
# the jar is self-contained — no TAILCLOAKIFY_* env vars or extra Caddy route.
#
# When bumping the Tailcloakify version, re-check both color schemes: the
# generator remaps the theme's compiled classes by color value, so new/changed
# utilities in the theme may need a mapping tweak in the script.
{
  fetchurl,
  python3,
  runCommand,
  unzip,
  zip,
}:
let
  version = "1.3.2";
  src = fetchurl {
    url = "https://github.com/ALMiG-Kompressoren-GmbH/tailcloakify/releases/download/v${version}/keycloak-theme-for-kc-all-other-versions.jar";
    hash = "sha256-V+yv/lxnHjja9nqHifJoNKudS9ydStCD6cEjJOb13xc=";
  };
in
runCommand "keycloak-theme-tailcloakify-dark-${version}.jar"
  {
    nativeBuildInputs = [
      python3
      unzip
      zip
    ];
  }
  ''
    python3 ${./tailcloakify-dark.gen.py} ${src} ${version} > dark.css

    mkdir extracted
    unzip -q ${src} -d extracted

    css="$(echo extracted/theme/Tailcloakify/login/resources/dist/assets/KcPage-*.css)"
    test "$(echo "$css" | wc -w)" -eq 1
    test -f "$css"
    cat dark.css >> "$css"

    cp ${src} $out
    chmod u+w $out
    (cd extracted && zip -q $out "''${css#extracted/}")
  ''
