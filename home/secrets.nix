{
  config,
  lib,
  pkgs,
  ...
}:

{
  config = {
    age = {
      secrets = {
        openrouter-api-key.file = ./secrets/openrouter-api-key.age;
        openai-api-key.file = ./secrets/openai-api-key.age;
        anthropic-api-key.file = ./secrets/anthropic-api-key.age;
        google-api-key.file = ./secrets/google-api-key.age;
        bluesky-app-secret.file = ./secrets/bluesky-app-secret.age;
      };

      identityPaths = [
        "/home/beat/.ssh/id_rsa"
        "/home/beat/.ssh/id_ed25519"
      ];
    };

    home.sessionVariables = {
      OPENROUTER_API_KEY = "$(cat ${config.age.secrets.openrouter-api-key.path})";
      OPENAI_API_KEY = "$(cat ${config.age.secrets.openai-api-key.path})";
      ANTHROPIC_API_KEY = "$(cat ${config.age.secrets.anthropic-api-key.path})";
      GOOGLE_API_KEY = "$(cat ${config.age.secrets.google-api-key.path})";
      BLUESKY_APP_SECRET = "$(cat ${config.age.secrets.bluesky-app-secret.path})";
    };
  };
}
