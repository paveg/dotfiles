# The credential-read guard of docs/adr/0007-agent-guardrails.md, under a name
# that AGENTS.md allows a tracked file to carry. lib/guard.sh runs it and holds
# the tier contract.

guard_subject='The sensitive-read guard'

# No ask rule, so no ask reason; the engine requires the variable.
guard_ask_why=''

guard_advice='These paths hold credentials, cluster access, or shell history that must not reach an agent transcript. Take the value from its vault at run time instead: op run with an env file of op:// references that is not itself a protected name (a committed template such as .env.example, or config/local.env), ksm exec, or ghtkn exec.'

name_end='([^[:alnum:]_-]|$)'

# A name counts wherever it stands as a path segment, because no regex can
# require a path to be home-rooted: `~user/.ssh`, `//Users/x/.ssh` and
# `./../.ssh` all reach the same files. This repository's own tracked copies,
# home/.ssh/config and home/.config/ghtkn/, are therefore denied in Bash too;
# the Read tool reaches them, and the deny reason names the override.
guard_protect() { # <id> <ERE for the name>
  guard_rule "name-$1" deny "${guard_name_start}$2${name_end}"
}

guard_protect ssh '[.]ssh'
guard_protect aws '[.]aws'
guard_protect kube '[.]kube'
guard_protect kubeconfig 'kubeconfig'
guard_protect gcloud '[.]config/gcloud'
guard_protect config-vault '[.]config/(1password|op|keeper|ksm|ghtkn)'
guard_protect dot-vault '[.](1password|keeper|ghtkn)'
guard_protect share-vault '[.]local/share/(ghtkn|atuin)'
guard_protect atuin '[.]atuin'
guard_protect claude-credentials '[.]claude/[.]credentials[.]json'
guard_protect codex-auth '[.]codex/auth[.]json'
guard_protect dotenv '[.]env'
# Tool credentials the Read rules name: the sops age key (under ~/.config, or
# ~/Library/Application Support on a macOS shell without XDG_CONFIG_HOME),
# argocd's token (its XDG directory or the legacy ~/.argocd), Docker's
# registry auths, the GnuPG keyring, saml2aws's session and libpq's passwords.
guard_protect sops-age 'sops/age'
guard_protect argocd '([.]config/argocd|[.]argocd)'
guard_protect docker-config '[.]docker/config[.]json'
guard_protect gnupg '[.]gnupg'
guard_protect saml2aws '[.]saml2aws'
guard_protect pgpass '[.]pgpass'

# No shape rules. A path built at run time (`~/.ss*`, `x=.ss; cat ~/${x}h`,
# `cd ~ && cat .{ssh,aws}/x`) passes this guard: asking about every dot-name
# next to an expansion asked about most commands in a dotfiles checkout, and a
# regex cannot close the class anyway. The sandbox's denyRead is the boundary
# for it (docs/adr/0007-agent-guardrails.md).

# Committed templates, exempt where the token stands alone.
guard_exempt_tokens=(
  '.env.example'
  '.env.sample'
  '.env.template'
)
