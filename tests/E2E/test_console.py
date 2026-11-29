"""End-to-end tests with a real console and real key presses (claude is simulated).

Run:  python -m unittest discover -s tests/E2E -v      (Windows 10 1809 or later)
"""
import unittest

from conpty import ConsoleSession
from sandbox import CMD, Sandbox

PROMPT = "Choice:"


class ConsoleTests(unittest.TestCase):
    def setUp(self):
        self.sandbox = Sandbox()
        self.session = None

    def tearDown(self):
        if self.session:
            self.session.close()
        self.sandbox.remove()

    def start(self, command=None, extra_environment=None):
        environment = self.sandbox.environment()
        environment.update(extra_environment or {})
        self.session = ConsoleSession(command or self.sandbox.launcher_command(), self.sandbox.project, environment)
        return self.session

    def calls(self):
        return [" ".join(call["args"]) for call in self.sandbox.calls()]

    def test_single_key_menu_and_clean_exit(self):
        session = self.start()
        session.expect(PROMPT)
        session.send("?")
        session.expect("Quick help")
        session.expect(PROMPT)
        session.send("\r")
        session.expect("FAKE AGENT VIEW")
        session.expect(PROMPT)
        session.send("x")
        session.expect("Bye.")
        self.assertEqual(session.wait_exit(), 0)
        self.assertEqual(self.calls(), ["agents"])

    def test_window_survives_background_move_and_opens_agent_view(self):
        """Regression test for the defect that started the project."""
        self.sandbox.sessions([], after_run=False)
        self.sandbox.sessions([{"id": "bbbb2222", "kind": "background", "cwd": "__CWD__", "name": "demo",
                                "state": "working", "startedAt": "__NOW__"}], after_run=True)
        session = self.start()
        session.expect(PROMPT)
        session.send("n")
        session.expect("Session moved to the background: bbbb2222")
        session.expect("FAKE AGENT VIEW")
        session.expect(PROMPT)
        self.assertTrue(session.is_running())
        self.assertEqual(self.calls(), ["", "agents"])

    def test_menu_is_written_below_what_the_child_printed(self):
        """Resetting the terminal must not move the cursor over earlier output."""
        lines = [f"child-output-line-{n}" for n in range(1, 7)]
        self.sandbox.scenario(sessionText="|".join(lines))
        session = self.start()
        session.expect(PROMPT)
        session.send("n")
        session.expect(PROMPT)
        shown = [line.rstrip() for line in session.screen(history=500).splitlines()]
        for line in lines:
            self.assertIn(line, shown, "child output was overwritten")
        header = max(i for i, line in enumerate(shown) if line.startswith(" Moorkeep "))
        self.assertGreater(header, shown.index(lines[-1]))

    def test_ctrl_c_in_the_menu_does_not_close_it(self):
        session = self.start()
        session.expect(PROMPT)
        session.send("\x03")
        session.expect("press X to exit")
        session.expect(PROMPT)
        self.assertTrue(session.is_running())

    def test_ctrl_c_stops_the_child_but_not_the_menu(self):
        self.sandbox.scenario(interactive="wait")
        session = self.start()
        session.expect(PROMPT)
        session.send("n")
        session.expect("FAKE WAITING")
        session.send("\x03", settle=1.0)
        session.expect("claude exited with code", timeout=20)  # well before the 30 s wait ends
        session.expect(PROMPT)
        self.assertTrue(session.is_running())
        session.send("x")
        self.assertEqual(session.wait_exit(), 0)

    def test_typed_folder_path_is_used(self):
        session = self.start()
        session.expect(PROMPT)
        session.send("p")
        session.expect("Folder:")
        session.send(f'"{self.sandbox.home}"\r')
        session.expect("Working folder: ")
        session.expect(PROMPT)
        session.send("n")
        session.expect("FAKE SESSION")
        session.expect(PROMPT)
        self.assertEqual(self.sandbox.calls()[-1]["cwd"].lower(), self.sandbox.home.lower())

    def test_installed_shim_keeps_the_window_open_on_errors(self):
        shim = self.sandbox.install()
        self.sandbox.write(self.sandbox.config, "{ this is not json")
        session = self.start(command=f'"{CMD}" /d /c ""{shim}""')
        session.expect("not valid JSON")
        session.expect("Moorkeep exited with code 78")
        self.assertTrue(session.is_running(), "the window must wait for the user")
        session.send(" ")
        self.assertEqual(session.wait_exit(), 78)
        self.assertEqual(self.sandbox.calls(), [])

    def test_installed_shim_runs_the_menu(self):
        shim = self.sandbox.install()
        session = self.start(command=f'"{CMD}" /d /c ""{shim}""')
        session.expect(PROMPT, timeout=60)
        session.send("n")
        session.expect("FAKE SESSION")
        session.expect(PROMPT)
        session.send("x")
        self.assertEqual(session.wait_exit(), 0)
        self.assertIsNone(self.sandbox.calls()[0]["env"]["PSExecutionPolicyPreference"])


if __name__ == "__main__":
    unittest.main()
