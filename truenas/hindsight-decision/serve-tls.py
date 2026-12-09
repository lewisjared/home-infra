"""Authenticated System One endpoint with TLS and no CPU fallback."""
from pathlib import Path

import torch
import uvicorn
from hindsight_decision.model import DecisionModel
from hindsight_decision.server import app

runtime = Path('/run/hindsight-decision')
key = (runtime / 'bearer').read_text().strip()
if len(key) < 32 or any(char.isspace() for char in key):
    raise SystemExit('Invalid decision bearer')
if not torch.cuda.is_available() or not torch.cuda.is_bf16_supported():
    raise SystemExit('A BF16-capable CUDA device is required')
model_path = '/opt/decision-model'
model = DecisionModel.from_pretrained(model_path, device='cuda', dtype='bfloat16', max_request_tokens=8192)
print(f'Decision model ready on {model.device} ({model.dtype})', flush=True)
uvicorn.run(app(model, model_path, None, key), host='0.0.0.0', port=8000,
            ssl_certfile=str(runtime / 'server.pem'), ssl_keyfile=str(runtime / 'server.key'),
            access_log=False, limit_concurrency=8)
