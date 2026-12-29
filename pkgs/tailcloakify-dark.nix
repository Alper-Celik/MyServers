# Tailcloakify (Keycloakify login/email theme) with the generated dark-mode
# stylesheet appended to its compiled CSS. The upstream jar has no dark mode;
# `tailcloakify-dark.css` only adds `@media (prefers-color-scheme: dark)` rules
# (light mode is untouched), so appending it to the theme's `KcPage-*.css`
# makes the jar self-contained — no TAILCLOAKIFY_* env vars or extra Caddy route.
#
# When bumping the Tailcloakify version, regenerate the stylesheet from the new
# jar and re-check both color schemes (see tailcloakify-dark.gen.py).
{
  fetchurl,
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
      unzip
      zip
    ];
  }
  ''
    mkdir extracted
    unzip -q ${src} -d extracted

    css="$(echo extracted/theme/Tailcloakify/login/resources/dist/assets/KcPage-*.css)"
    test "$(echo "$css" | wc -w)" -eq 1
    test -f "$css"
    cat ${./tailcloakify-dark.css} >> "$css"

    cp ${src} $out
    chmod u+w $out
    (cd extracted && zip -q $out "''${css#extracted/}")
  ''
