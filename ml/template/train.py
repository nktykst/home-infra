"""学習スクリプトの雛形。

夜間の電源オフで SIGTERM が届いてもチェックポイントを保存して終了し、
翌朝 `uv run train.py` で続きから再開できるようにしてある。
"""
import signal
from pathlib import Path

import torch
from torch.utils.tensorboard import SummaryWriter

CKPT = Path("checkpoints/last.pt")
stop = False


def _on_term(signum, frame):
    global stop
    stop = True  # 現在のステップを終えてから保存して抜ける


signal.signal(signal.SIGTERM, _on_term)
signal.signal(signal.SIGINT, _on_term)


def main(total_steps: int = 10_000) -> None:
    dev = "cuda" if torch.cuda.is_available() else "cpu"
    print(f"device={dev}", torch.cuda.get_device_name(0) if dev == "cuda" else "")
    model = torch.nn.Sequential(torch.nn.Linear(512, 1024), torch.nn.ReLU(), torch.nn.Linear(1024, 10)).to(dev)
    opt = torch.optim.AdamW(model.parameters(), lr=1e-3)
    step = 0
    if CKPT.exists():
        ck = torch.load(CKPT, map_location=dev)
        model.load_state_dict(ck["model"]); opt.load_state_dict(ck["opt"]); step = ck["step"]
        print(f"resumed from step {step}")
    log = SummaryWriter("runs/template")

    while step < total_steps and not stop:
        x = torch.randn(256, 512, device=dev)
        y = torch.randint(0, 10, (256,), device=dev)
        with torch.autocast(dev, dtype=torch.bfloat16, enabled=dev == "cuda"):
            loss = torch.nn.functional.cross_entropy(model(x), y)
        opt.zero_grad(set_to_none=True); loss.backward(); opt.step()
        step += 1
        if step % 100 == 0:
            log.add_scalar("loss", loss.item(), step)
        if step % 1000 == 0:
            save(model, opt, step)
    save(model, opt, step)
    print("stopped (checkpoint saved)" if stop else "done", "step", step)


def save(model, opt, step):
    CKPT.parent.mkdir(exist_ok=True)
    tmp = CKPT.with_suffix(".tmp")
    torch.save({"model": model.state_dict(), "opt": opt.state_dict(), "step": step}, tmp)
    tmp.replace(CKPT)  # 書き込み途中で電源が切れても壊れないように


if __name__ == "__main__":
    main()
