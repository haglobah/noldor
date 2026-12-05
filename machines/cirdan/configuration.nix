{
  imports = [

  ];

  # sslh (modules/sslh.nix) hands 443 to Caddy and sshd from the visitor's
  # own address instead of localhost, so Caddy, Flow (its garden stats,
  # the ask button's limit) and sshd's per-source penalties see real
  # addresses. The module adds the iptables marks and the policy route.
  services.sslh.settings.transparent = true;
}
