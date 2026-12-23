{
  # Dev shell for this personal fork. Kept in nix/ so evaluating it does not copy the repo into
  # the store. Node only has to match the major version package.json pins; pnpm switches itself to
  # the version in `packageManager`.
  inputs.nixpkgs.url = "github:nixos/nixpkgs/nixpkgs-unstable";

  outputs =
    { nixpkgs, ... }:
    {
      devShells = nixpkgs.lib.genAttrs [ "aarch64-darwin" "aarch64-linux" "x86_64-linux" ] (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          # No C compiler: Nix's would shadow Xcode's, which node-gyp and the desktop build need.
          default = pkgs.mkShellNoCC {
            T4_SHELL = "1";
            packages = with pkgs; [
              nodejs_26
              pnpm
              cargo
              rustc
              patchelf
            ];
          };
        }
      );
    };
}
