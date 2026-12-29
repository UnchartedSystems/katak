{
  pkgs,
  lib,
  config,
  ...
}:

let
  # Use headless JDK on Linux to avoid pulling X11/GUI dependencies onto servers
  jdkPkg =
    if pkgs.stdenv.hostPlatform.isLinux
    then pkgs.jdk25_headless
    else pkgs.jdk25;

  # Native production launcher script (intended for systemd ExecStart on Linux)
  katakRun = pkgs.writeShellApplication {
    name = "katak-run";
    runtimeInputs = [ jdkPkg ];
    inheritPath = false;
    text = ''
      if [ "$#" -lt 1 ]; then
        echo "Usage: katak-run <path-to-uberjar> [app-args...]" >&2
        exit 64
      fi

      jar="$1"
      shift

      if [[ ! -f "$jar" || ! -r "$jar" ]]; then
        echo "Cannot read jar: $jar" >&2
        exit 66
      fi

      export JAVA_HOME="${jdkPkg.home}"
      export SSL_CERT_FILE="''${SSL_CERT_FILE:-${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt}"

      jvm_opts=()
      if [[ -n "''${KATAK_JVM_ARGS_FILE:-}" ]]; then
        if [[ ! -r "$KATAK_JVM_ARGS_FILE" ]]; then
          echo "Cannot read JVM argument file: $KATAK_JVM_ARGS_FILE" >&2
          exit 66
        fi
        jvm_opts+=("@$KATAK_JVM_ARGS_FILE")
      fi

      exec "${jdkPkg}/bin/java" \
        -XX:+UseCompactObjectHeaders \
        --enable-native-access=ALL-UNNAMED \
        "''${jvm_opts[@]}" \
        -jar "$jar" "$@"
    '';
  };
in
{
  # --- Base (shared across dev, build, prod, and web) ---
  languages.java = {
    enable = true;
    jdk.package = jdkPkg;
    lsp.enable = false; # Clojure project; avoid pulling jdt-language-server
  };

  packages = [
    pkgs.sqlite
  ];

  profiles = {
    # Lean runtime & ops shell for Linux servers (`devenv -P prod shell`)
    prod.module = {
      packages = [
        pkgs.cacert
        pkgs.jq
        katakRun
      ];
    };

    # CI, static analysis, testing, and uberjar packaging (`devenv -P build shell`)
    build.module = {
      languages.clojure = {
        enable = true;
        lsp.enable = lib.mkDefault false;
      };

      packages = [
        pkgs.babashka
        pkgs.clj-kondo
        pkgs.git
      ];

      enterTest = ''
        test -x "$DEVENV_PROFILE/bin/clojure"
        test -x "$DEVENV_PROFILE/bin/clj-kondo"
        test -x "$DEVENV_PROFILE/bin/bb"
        test -x "$DEVENV_PROFILE/bin/git"

        "$DEVENV_PROFILE/bin/clojure" --version
        "$DEVENV_PROFILE/bin/clj-kondo" --version
        "$DEVENV_PROFILE/bin/bb" --version
      '';
    };

    # Full local developer & agent experience (default via devenv.yaml)
    dev = {
      extends = [ "build" ];
      module = {
        languages.clojure.lsp.enable = true;

        packages = [
          pkgs.ripgrep
          pkgs.jq
          pkgs.curl
        ] ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
          pkgs.lsof
        ];

        scripts.katak-nrepl = {
          description = "Start Katak's development nREPL server (loopback, ephemeral port)";
          exec = ''
            set -euo pipefail
            cd "$DEVENV_ROOT"
            exec "$DEVENV_PROFILE/bin/clojure" \
              -Srepro -M:dev:test:nrepl
          '';
        };

        scripts.katak-mcp = {
          description = "Start Katak's pinned clojure-mcp server (:repl profile)";
          exec = ''
            set -euo pipefail
            cd "$DEVENV_ROOT"
            exec "$DEVENV_PROFILE/bin/clojure" \
              -Srepro -T:mcp :config-profile :repl
          '';
        };

        enterTest = ''
          test -x "$DEVENV_PROFILE/bin/clojure-lsp"
          test -x "$DEVENV_PROFILE/bin/rg"
          test -x "$DEVENV_PROFILE/bin/katak-nrepl"
          test -x "$DEVENV_PROFILE/bin/katak-mcp"
        '' + lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
          test -x "$DEVENV_PROFILE/bin/lsof"
        '';
      };
    };

    # Opt-in ClojureScript / web tooling (`devenv -P dev -P web shell`)
    web.module = {
      languages.javascript = {
        enable = true;
        package = pkgs.nodejs;
        pnpm.enable = true;
        lsp.enable = false;
      };
    };
  };

  # Native, non-containerized production runtime artifact:
  # Build on Linux with `devenv --no-tui -P prod build outputs.prod-runtime`,
  # register a permanent Nix GC root, and point systemd ExecStart at `<root>/bin/katak-run`
  outputs = {
    prod-runtime = pkgs.buildEnv {
      name = "katak-prod-runtime";
      paths = [
        katakRun
        jdkPkg
        (lib.getBin pkgs.sqlite)
        pkgs.cacert.out
      ];
      pathsToLink = [
        "/bin"
        "/etc/ssl/certs"
      ];
      postBuild = ''
        for exe in java katak-run sqlite3; do
          test -x "$out/bin/$exe" || exit 1
        done
        test -r "$out/etc/ssl/certs/ca-bundle.crt" || exit 1
      '';
    };
  };

  # Smoke test for `devenv test` across profiles
  enterTest = ''
    test -x "$DEVENV_PROFILE/bin/java"
    test -x "$DEVENV_PROFILE/bin/sqlite3"
    test "$JAVA_HOME/bin/java" -ef "$DEVENV_PROFILE/bin/java"

    "$DEVENV_PROFILE/bin/java" -version 2>&1 | grep -E 'version "25(\.|")'
    "$DEVENV_PROFILE/bin/java" \
      -XX:+UseCompactObjectHeaders \
      --enable-native-access=ALL-UNNAMED \
      -version

    test "$("$DEVENV_PROFILE/bin/sqlite3" :memory: 'SELECT 6 * 7;')" = "42"
  '';
}
