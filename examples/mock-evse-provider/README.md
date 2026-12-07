# Mock EVSE Provider Example

Reference adapter implementing **Domikia Provider Protocol v1** (`contract/schema/provider.schema.json`) using only Python 3 standard library.

## Run

```bash
python3 server.py --host 127.0.0.1 --port 8092 --token demo-provider-token
```

Then enable `direct_charger` in your `bff/config.yaml` (pointing `token_file` to a file containing `demo-provider-token`).
