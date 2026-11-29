"""A throwaway world for end-to-end runs: simulated claude, synthetic data only."""
import json
import os
import shutil
import subprocess
import tempfile
import time

REPOSITORY = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SYSTEM_ROOT = os.environ.get("SystemRoot", r"C:\Windows")
POWERSHELL = os.path.join(SYSTEM_ROOT, r"System32\WindowsPowerShell\v1.0\powershell.exe")
CMD = os.path.join(SYSTEM_ROOT, r"System32\cmd.exe")
COMPILER = os.path.join(SYSTEM_ROOT, r"Microsoft.NET\Framework64\v4.0.30319\csc.exe")


class Sandbox:
    def __init__(self, parent=None):
        # realpath expands an 8.3 TEMP such as RUNNER~1, which programs report in long form.
        self.root = os.path.realpath(tempfile.mkdtemp(prefix="moorkeep-test-e2e-", dir=parent))
        self.bin = self._folder("bin")
        self.fake = self._folder("fake")
        self.state = self._folder("state")
        self.home = self._folder("home")
        self.project = self._folder("projects", "alpha")
        self.claude = os.path.join(self.bin, "claude.exe")
        source = os.path.join(REPOSITORY, "tests", "Fixtures", "FakeClaude.cs")
        subprocess.run([COMPILER, "-nologo", "-target:exe", f"-out:{self.claude}", source], check=True,
                       stdout=subprocess.DEVNULL)
        self.config = os.path.join(self.root, "config.json")
        self.configure()

    def _folder(self, *parts):
        path = os.path.join(self.root, *parts)
        os.makedirs(path, exist_ok=True)
        return path

    def configure(self, **settings):
        data = {"schemaVersion": 1, "claudePath": self.claude, "language": "en"}
        data.update(settings)
        self.write(self.config, json.dumps(data))

    def scenario(self, **values):
        self.write(os.path.join(self.fake, "scenario.txt"), "\n".join(f"{k}={v}" for k, v in values.items()))

    def sessions(self, sessions, after_run=False):
        name = "after.json" if after_run else "sessions.json"
        text = json.dumps(sessions).replace('"__NOW__"', "__NOW__").replace('"__OLD__"', "__OLD__")
        self.write(os.path.join(self.fake, name), text)

    @staticmethod
    def write(path, text):
        with open(path, "w", encoding="utf-8", newline="") as handle:
            handle.write(text)

    def calls(self):
        path = os.path.join(self.fake, "calls.jsonl")
        if not os.path.exists(path):
            return []
        with open(path, encoding="utf-8") as handle:
            records = [json.loads(line) for line in handle if line.strip()]
        return [r for r in records if r["args"][:2] != ["agents", "--json"]]

    def environment(self):
        # Start clean: nothing from a surrounding Claude Code or Moorkeep session.
        environment = {k: v for k, v in os.environ.items()
                       if not k.upper().startswith(("CLAUDE", "ANTHROPIC", "MOORKEEP"))
                       and k.upper() not in ("PSEXECUTIONPOLICYPREFERENCE", "PSMODULEPATH", "WT_SESSION", "MSYSTEM")}
        for key in [k for k in environment if k.upper() in ("PATH", "USERPROFILE")]:
            del environment[key]
        environment.update({
            "PATH": ";".join([self.bin, os.path.join(SYSTEM_ROOT, "System32"), SYSTEM_ROOT]),
            "USERPROFILE": self.home,
            "MOORKEEP_CONFIG": self.config,
            "MOORKEEP_STATE_DIR": self.state,
            "MOORKEEP_FAKE_DIR": self.fake,
        })
        return environment

    def launcher_command(self, arguments=""):
        script = os.path.join(REPOSITORY, "src", "moorkeep.ps1")
        return f'"{POWERSHELL}" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "{script}" {arguments}'

    def install(self):
        """Installs from the source tree into the sandbox and returns the shim path."""
        target = os.path.join(self.root, "install", "Moorkeep")
        installer = os.path.join(REPOSITORY, "scripts", "Install.ps1")
        subprocess.run([POWERSHELL, "-NoProfile", "-ExecutionPolicy", "RemoteSigned", "-File", installer,
                        "-InstallRoot", target, "-ConfigPath", self.config],
                       check=True, env=self.environment(), stdout=subprocess.DEVNULL)
        return os.path.join(target, "moorkeep.cmd")

    def remove(self):
        for _ in range(20):
            try:
                shutil.rmtree(self.root)
                return
            except OSError:
                time.sleep(0.2)
