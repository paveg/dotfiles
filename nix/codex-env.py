# Merge the env of a Claude settings layer into [shell_environment_policy].set
# of Codex's config.toml, keeping every other entry (docs/design.md "Agent
# signing"). Codex writes the file too, so it is edited in place, never linked.
# Usage: codex-env <settings-layer.json> <config.toml>
import json
import os
import sys
import tempfile

import tomlkit

layer, target = sys.argv[1:]
with open(layer) as f:
    env = json.load(f)["env"]
doc = tomlkit.document()
if os.path.exists(target):
    with open(target) as f:
        doc = tomlkit.parse(f.read())
policy = doc.setdefault("shell_environment_policy", tomlkit.table())
values = policy.setdefault("set", tomlkit.inline_table())
if all(values.get(k) == v for k, v in env.items()):
    print(f"codex-env: {target} is unchanged")
    sys.exit(0)
for k, v in env.items():
    values[k] = v
directory = os.path.dirname(target)
os.makedirs(directory, exist_ok=True)
fd, tmp = tempfile.mkstemp(dir=directory, prefix=".config.toml.")
with os.fdopen(fd, "w") as f:
    f.write(tomlkit.dumps(doc))
os.chmod(tmp, 0o600)
os.replace(tmp, target)
print(f"codex-env: wrote {target}")
