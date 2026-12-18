{
  lib,
  buildPythonPackage,
  octodns,
  pytestCheckHook,
  pythonOlder,
  setuptools,
  requests,

  src,
}:
buildPythonPackage rec {
  pname = "octodns-cloudflare";
  version = "2.0.1";
  pyproject = true;

  inherit src;

  nativeBuildInputs = [
    setuptools
  ];

  propagatedBuildInputs = [
    octodns
    requests
  ];

}
