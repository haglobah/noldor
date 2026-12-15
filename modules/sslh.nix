{ pkgs, ... }:
{
  # Share port 443 between sshd and Caddy. School networks (FortiGate)
  # block outbound 22 but pass raw SSH on 443, so sslh listens on 443,
  # probes the first client bytes, and routes SSH to sshd and TLS to
  # Caddy on its moved-aside https port.
  services.sslh = {
    enable = true;
    settings = {
      # sshd and Caddy see the visitor's address instead of localhost (the
      # module adds the iptables marks and the policy route). The targets
      # are IPv4: sslh connects from the client's own address, which cannot
      # reach ::1.
      transparent = true;
      # OpenSSH clients send their banner immediately; on-timeout only
      # catches clients that wait for the server banner first.
      on-timeout = "ssh";
      protocols = [
        {
          name = "ssh";
          host = "127.0.0.1";
          port = "22";
          service = "ssh";
        }
        {
          name = "tls";
          host = "127.0.0.1";
          port = "4443";
        }
      ];
    };
  };

  # The transparent mode's policy rule and route (fwmark 0x2 → table 100) are
  # sslh's own, set in its pre-start. networkd drops rules it does not manage
  # whenever it reconfigures: a container's veth coming up in a deploy took
  # 443 down on orthanc for 7 minutes (Dec 15) until sslh was restarted.
  systemd.network.config.networkConfig = {
    ManageForeignRoutingPolicyRules = false;
    ManageForeignRoutes = false;
  };
  # And should anything else take them away, they come back within seconds
  # (re-adding them disturbs no connection; restarting sslh would).
  systemd.services.sslh-rule-guard = {
    description = "Keep sslh's transparent-mode policy rule and route";
    after = [ "sslh.service" ];
    bindsTo = [ "sslh.service" ];
    wantedBy = [ "sslh.service" ];
    path = [ pkgs.iproute2 ];
    script = ''
      while sleep 5; do
        ip rule show fwmark 0x2 | grep -q 'lookup 100' || ip rule add fwmark 0x2 lookup 100
        ip route show table 100 | grep -q '^local default' || ip route add local 0.0.0.0/0 dev lo table 100
      done
    '';
    serviceConfig.Restart = "always";
  };

  services.caddy = {
    # Externally still 443, via sslh. TLS-ALPN ACME challenges keep
    # working because sslh forwards them to Caddy like any other TLS.
    httpsPort = 4443;
    # Without this, http:// visitors would be redirected to the
    # unreachable https://<host>:4443. https:// URLs are unaffected.
    globalConfig = ''
      auto_https disable_redirects
    '';
  };
}
