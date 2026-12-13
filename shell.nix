let
  # Pin OpenTofu to the same version used by the existing workstation setup.
  nixpkgs = builtins.fetchTarball {
    url = "https://codeload.github.com/NixOS/nixpkgs/tar.gz/389ed85304b281ca7f306cf8a1eb4378651ca44e";
    sha256 = "03zr4hwzx59i3ih4dz19nsybrdy0w83s7c0ghhp8aaxj4cx26ryx";
  };
  pkgs = import nixpkgs {
    config = { };
    overlays = [ ];
  };
in
pkgs.mkShellNoCC {
  packages = [ pkgs.opentofu ];

  shellHook = ''
    if TF_VAR_state_encryption_passphrase="$(op read 'op://Development/opentofu-state-passphrase/credential')" &&
      [ "''${#TF_VAR_state_encryption_passphrase}" -ge 16 ]; then
      export TF_VAR_state_encryption_passphrase
    else
      unset TF_VAR_state_encryption_passphrase
      printf '%s\n' 'OpenTofu state passphrase unavailable. Sign in to 1Password and re-enter nix-shell.' >&2
    fi
  '';
}
