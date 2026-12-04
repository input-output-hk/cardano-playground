{
  # Uncomment for node service debugging
  # flake.config.cardano-parts.pkgs.special.cardano-node-service = "${flake.inputs.cardano-node-service.outPath}/nix/nixos";

  perSystem = {
    config,
    inputs',
    pkgs,
    ...
  }: {
    cardano-parts = {
      shell.global = {
        defaultShell = "ops";
        extraPkgs =
          [
            config.packages.pre-push
            # Respin specs: scripts/playground/respin/*.ncl
            pkgs.nickel
            # Reads one node's mempool over N2C and reports the tx-firehose
            # colours it holds. Also in systemPackages on every leios machine.
            inputs'.cardano-node-leios.packages.mempool-monitor-static
          ]
          ++ (with inputs'.metsuke.packages; [
            duckdb
            metsuke
            metsuke-allowlist
            metsuke-fetch
            metsuke-server
          ]);
      };

      # Note that these package config assignments impact not only the devShell which utilize
      # the defined cardano-parts pkgs, but also deployable cluster groups which also may utilize them.
      #
      # Temporarily set all node and cli packages to the X.Y.Z tag
      # pkgs = {
      #   # inherit (flake.inputs.cardanoTest.packages.${system}) cardano-cli cardano-node;
      #   cardano-cli-ng = flake.inputs.cardanoTest.packages.${system}.cardano-cli;
      #   cardano-node-ng = flake.inputs.cardanoTest.packages.${system}.cardano-node;
      #   cardano-tracer-ng = flake.inputs.cardanoTest.packages.${system}.cardano-tracer;
      #   snapshot-converter-ng = flake.inputs.cardanoTest.packages.${system}.snapshot-converter;
      # };
    };
  };
}
