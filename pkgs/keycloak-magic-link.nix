# Copied from nixpkgs pkgs/by-name/ke/keycloak/keycloak-magic-link/default.nix
# (pinned nixpkgs carries 0.94; master 0.100) bumped to upstream v0.108, which
# is built against Keycloak 26.8.3 (we run 26.8.4). Drop the local copy when
# the pinned nixpkgs catches up.
{
  lib,
  fetchFromGitHub,
  maven,
  nix-update-script,
}:

maven.buildMavenPackage (finalAttrs: {
  pname = "keycloak-magic-link";
  version = "0.108";

  src = fetchFromGitHub {
    owner = "p2-inc";
    repo = "keycloak-magic-link";
    tag = "v${finalAttrs.version}";
    hash = "sha256-O1Dt/r80Xvh+totbl+DT+kxGNDhYrNHkUzevPlWfOcw=";
  };

  mvnHash = "sha256-RzLLOMi6I6nB48B0HGeu/TUuc5W7ywT7OGUPAAXiUE8=";

  # skip the spotless git check and sandbox-incompatible unit tests
  mvnParameters = "-DskipTests -Dspotless.check.skip=true";

  strictDeps = true;
  __structuredAttrs = true;

  installPhase = ''
    runHook preInstall
    install -Dm644 target/keycloak-magic-link-${finalAttrs.version}.jar $out/keycloak-magic-link-${finalAttrs.version}.jar
    runHook postInstall
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    homepage = "https://github.com/p2-inc/keycloak-magic-link";
    changelog = "https://github.com/p2-inc/keycloak-magic-link/releases/tag/v${finalAttrs.version}";
    description = "Magic Link Authentication for Keycloak";
    license = lib.licenses.elastic20;
    maintainers = with lib.maintainers; [
      lykos153
      anish
    ];
  };
})
