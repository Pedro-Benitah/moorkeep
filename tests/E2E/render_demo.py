"""Renders assets/demo.svg from a real run of Moorkeep in a pseudo console.

The launcher is real; the claude program is the test double and every name and path
is synthetic.  Run:  python tests/E2E/render_demo.py
"""
import html
import os

from conpty import ConsoleSession
from sandbox import REPOSITORY, Sandbox

COLUMNS, ROWS = 124, 26
FRAME_SECONDS = 4


def capture():
    # A short, neutral parent keeps every path whole so it can be replaced below.
    sandbox = Sandbox(parent=os.environ.get("PUBLIC"))
    project = sandbox._folder("projects", "storefront-api")
    existing = {"id": "3fa9c1d2", "kind": "background", "cwd": project, "name": "fix-flaky-checkout-test",
                "state": "working", "pid": 4242, "startedAt": 1}
    moved = {"id": "7c9e2f10", "kind": "background", "cwd": "__CWD__", "name": "add-order-export",
             "state": "working", "pid": 4243, "startedAt": "__NOW__"}
    sandbox.sessions([existing])
    sandbox.sessions([existing, moved], after_run=True)
    sandbox.scenario(
        clearScreen="yes",
        sessionText="(simulated Claude Code session)||> add an order export endpoint|  working on it...||> /bg",
        sessionTextDelayMs=2500,
        agentText="(simulated Claude Code agent view)||  Working|    add-order-export          writing the endpoint|"
                  "    fix-flaky-checkout-test   running the test suite||  > describe a task for a new session",
        agentTextDelayMs=3000,
    )
    session = ConsoleSession(sandbox.launcher_command(), project, sandbox.environment(), COLUMNS, ROWS)
    frames = []

    def frame(caption):
        text = session.screen().replace(sandbox.root, r"C:\demo")
        frames.append((caption, text.split("\n")[-ROWS:]))

    try:
        session.expect("Choice:")
        frame("1. The menu stays open")
        session.send("n")
        session.expect("> /bg")
        frame("2. Inside a session, /bg is typed")
        session.expect("add-order-export          writing")
        frame("3. Moorkeep keeps the window and opens the agent view")
        session.expect("Choice:")
        frame("4. Back to the menu, both sessions still running")
        session.send("x")
        session.wait_exit()
    finally:
        session.close()
        sandbox.remove()
    return frames


def render(frames):
    width, line_height, top = 920, 17, 62
    height = top + ROWS * line_height + 16
    total = len(frames) * FRAME_SECONDS
    share = 100 / len(frames)
    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}" '
        'role="img" aria-label="Moorkeep demo: after /bg the window returns to the menu and opens the agent view">',
        "<style>",
        "text{font-family:Consolas,'Cascadia Mono',Menlo,monospace;font-size:13px;fill:#d6deeb;white-space:pre}",
        ".caption{font-size:13px;fill:#7fdbca;font-weight:bold}",
        f".frame{{opacity:0;animation:show {total}s infinite}}",
        f"@keyframes show{{0%{{opacity:1}}{share - 0.01:.2f}%{{opacity:1}}{share:.2f}%{{opacity:0}}100%{{opacity:0}}}}",
    ]
    for index in range(len(frames)):
        parts.append(f".f{index}{{animation-delay:{index * FRAME_SECONDS}s}}")
    parts.append("@media (prefers-reduced-motion:reduce){.frame{animation:none}.f0{opacity:1}}")
    parts.append("</style>")
    parts.append(f'<rect width="{width}" height="{height}" rx="10" fill="#0b1526"/>')
    for offset, color in enumerate(("#ff5f56", "#ffbd2e", "#27c93f")):
        parts.append(f'<circle cx="{20 + offset * 18}" cy="18" r="5" fill="{color}"/>')
    parts.append('<text x="84" y="22" fill="#8296b0">Moorkeep (real launcher, simulated claude, synthetic data)</text>')
    for index, (caption, lines) in enumerate(frames):
        parts.append(f'<g class="frame f{index}">')
        parts.append(f'<text class="caption" x="16" y="44">{html.escape(caption)}</text>')
        for row, line in enumerate(lines):
            clipped = line[:COLUMNS]
            if clipped.strip():
                parts.append(f'<text xml:space="preserve" x="16" y="{top + row * line_height}">{html.escape(clipped)}</text>')
        parts.append("</g>")
    parts.append("</svg>")
    return "\n".join(parts) + "\n"


if __name__ == "__main__":
    svg = render(capture())
    if "\\Users\\" in svg or "AppData" in svg:
        raise SystemExit("Refusing to write the demo: it contains a local path.")
    target = os.path.join(REPOSITORY, "assets", "demo.svg")
    with open(target, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(svg)
    print(f"wrote {target} ({len(svg)} bytes)")
