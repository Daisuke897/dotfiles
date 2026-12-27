{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    flake-parts.url = "github:hercules-ci/flake-parts";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    emacs-overlay.url = "github:nix-community/emacs-overlay";
    emacs-overlay.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = inputs@{ flake-parts, ... }:
    let
      mkEnv = { pkgs }:
        let
          myEmacs = pkgs.emacsWithPackagesFromUsePackage {
            # Linux: Wayland-native (pgtk) build. macOS: default build.
            package = if pkgs.stdenv.hostPlatform.isLinux then pkgs.emacs-pgtk else pkgs.emacs;

            config = ./init.el;

            alwaysEnsure = true;

            extraEmacsPackages = epkgs: [
              epkgs.use-package
              epkgs.treesit-grammars.with-all-grammars
            ] ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [
              epkgs.mozc
            ];
          };

          homePackages = [
            pkgs.typescript-language-server
            pkgs.vue-language-server
            pkgs.vscode-langservers-extracted
            pkgs.yaml-language-server
            pkgs.bash-language-server
            pkgs.texlab
            pkgs.rust-analyzer
            pkgs.fortls
            pkgs.ruff
            pkgs.ty
            pkgs.direnv
            pkgs.prettier
            pkgs.oxfmt
            pkgs.oxlint
            pkgs.shfmt
            pkgs.python3Packages.debugpy
            pkgs.uv
            pkgs.marksman
            pkgs.pandoc
            pkgs.taplo
            pkgs.dockerfile-language-server
            pkgs.forgejo-cli
            pkgs.nodejs
            pkgs.claude-agent-acp
            pkgs.python3Packages.cfn-lint
            pkgs.rassumfrassum
            pkgs.gdal
            pkgs.docker
            pkgs.docker-compose
            pkgs.drawio
          ] ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
            pkgs.docker-credential-helpers
            pkgs.colima
          ] ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [
            pkgs.mozc
          ];
        in
        {
          pkgs = pkgs;
          myEmacs = myEmacs;
          homePackages = homePackages;
        };
      mkHome = system: username: homeDirectory:
        let
          pkgs = import inputs.nixpkgs {
            inherit system;
            overlays = [ inputs.emacs-overlay.overlays.default ];
            # claude-agent-acp wraps nixpkgs' claude-code, which is unfree.
            config.allowUnfreePredicate = pkg:
              builtins.elem (inputs.nixpkgs.lib.getName pkg) [ "claude-code" ];
          };
          env = mkEnv { inherit pkgs; };
        in
        inputs.home-manager.lib.homeManagerConfiguration {
          pkgs = pkgs;
          modules = [
            ({ pkgs, ... }:
              let
                # GitHub-style HTML preview for Markdown: `pandoc-github FILE.md`
                githubCss = pkgs.fetchurl {
                  url = "https://cdn.jsdelivr.net/npm/github-markdown-css@5.8.1/github-markdown.css";
                  hash = "sha256-MNaimU8CBRRB7PsFr2UMc3P6X9W4JhHYj6m+q0VyAw0=";
                };
                beforeHtml = pkgs.writeText "pandoc-before.html" ''
                  <article class="markdown-body" style="max-width:980px;margin:0 auto;padding:45px">
                '';
                afterHtml = pkgs.writeText "pandoc-after.html" ''
                  </article>
                '';
                githubDefaults = pkgs.writeText "pandoc-github.yaml" ''
                  from: gfm
                  to: html5
                  standalone: true
                  embed-resources: true
                  metadata:
                    pagetitle: Preview
                  css:
                    - ${githubCss}
                  include-before-body:
                    - ${beforeHtml}
                  include-after-body:
                    - ${afterHtml}
                '';
                # microsoft/playwright-cli is not in nixpkgs. Browsers are not
                # downloaded at build time; run `playwright-cli install-browser`
                # or use an installed Chrome.
                playwright-cli = pkgs.buildNpmPackage rec {
                  pname = "playwright-cli";
                  version = "0.1.27";
                  src = pkgs.fetchFromGitHub {
                    owner = "microsoft";
                    repo = "playwright-cli";
                    rev = "v${version}";
                    hash = "sha256-Fmw8u25KkRBaBfHDe6O3ZXbTGQ8Gd+Y4aEz/0Z/xe9s=";
                  };
                  npmDepsHash = "sha256-534jscCnU71BM4rsi2A2rfrL10HJPu8Chf6QjgxFjpU=";
                  dontNpmBuild = true;
                  env.PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = "1";
                  meta.mainProgram = "playwright-cli";
                };
                pandoc-github = pkgs.writeShellScriptBin "pandoc-github" ''
                  exec ${pkgs.pandoc}/bin/pandoc -d ${githubDefaults} "$@"
                '';
              in
              {
              home.username = username;
              home.homeDirectory = homeDirectory;
              home.stateVersion = "26.05";

              programs.home-manager.enable = true;
              home.packages = env.homePackages ++ [ pandoc-github playwright-cli ];

              programs.emacs = {
                enable = true;
                package = env.myEmacs;
              };
              services.emacs = {
                enable = true;
                defaultEditor = true;
              };
              home.sessionVariables = {
                VUE_LSP_PATH = "${env.pkgs.vue-language-server}/lib";
                # Make claude-agent-acp use the locally installed Claude Code
                # instead of the nixpkgs one.
                CLAUDE_CODE_EXECUTABLE = "${homeDirectory}/.local/bin/claude";
              };
            })
          ];
        };
    in
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "x86_64-linux" "aarch64-darwin" ];
      flake.homeConfigurations = {
        "nakada0907@linux" = mkHome "x86_64-linux" "nakada0907" "/home/nakada0907";
        "daisuke@mac" = mkHome "aarch64-darwin" "daisuke" "/Users/daisuke";
      };
    };
}
