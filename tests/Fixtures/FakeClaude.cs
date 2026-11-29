// Test double for the Claude Code CLI (and, compiled as a window-less program, for
// wt.exe). It records how it was called and follows a scripted scenario.
// Scenario folder: MOORKEEP_FAKE_DIR, or the folder of the executable.
using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Text;
using System.Threading;

internal static class FakeClaude
{
    private static string Escape(string value)
    {
        if (value == null) return "null";
        var builder = new StringBuilder("\"");
        foreach (char c in value)
        {
            if (c == '"' || c == '\\') builder.Append('\\').Append(c);
            else if (c < ' ' || c > '~') builder.AppendFormat("\\u{0:x4}", (int)c);
            else builder.Append(c);
        }
        return builder.Append('"').ToString();
    }

    private static Dictionary<string, string> ReadScenario(string folder)
    {
        var values = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        string path = Path.Combine(folder, "scenario.txt");
        if (File.Exists(path))
        {
            foreach (string line in File.ReadAllLines(path))
            {
                int split = line.IndexOf('=');
                if (split > 0) values[line.Substring(0, split).Trim()] = line.Substring(split + 1).Trim();
            }
        }
        return values;
    }

    private static string Get(Dictionary<string, string> values, string key, string fallback)
    {
        string value;
        return values.TryGetValue(key, out value) ? value : fallback;
    }

    // Optional scripted screen text ('|' separates lines), used by the demo renderer.
    private static void Show(Dictionary<string, string> scenario, string key, string fallback)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        if (Get(scenario, "clearScreen", "no") == "yes") Console.Clear();
        Console.WriteLine(Get(scenario, key, fallback).Replace("|", Environment.NewLine));
        Thread.Sleep(int.Parse(Get(scenario, key + "DelayMs", "0")));
    }

    private static void Record(string folder, string program, string[] args)
    {
        var json = new StringBuilder("{\"program\":").Append(Escape(program)).Append(",\"args\":[");
        for (int i = 0; i < args.Length; i++) json.Append(i > 0 ? "," : "").Append(Escape(args[i]));
        json.Append("],\"cwd\":").Append(Escape(Environment.CurrentDirectory));
        json.Append(",\"env\":{");
        string[] names = { "CLAUDE_CONFIG_DIR", "ANTHROPIC_API_KEY", "ANTHROPIC_BASE_URL", "PSExecutionPolicyPreference", "PSModulePath", "MOORKEEP_SHIM" };
        for (int i = 0; i < names.Length; i++)
        {
            json.Append(i > 0 ? "," : "").Append(Escape(names[i])).Append(':')
                .Append(Escape(Environment.GetEnvironmentVariable(names[i])));
        }
        json.Append("}}");
        for (int attempt = 0; attempt < 20; attempt++)
        {
            try { File.AppendAllText(Path.Combine(folder, "calls.jsonl"), json + "\n"); return; }
            catch (IOException) { Thread.Sleep(25); }
        }
    }

    private static int Main(string[] args)
    {
        string location = Assembly.GetExecutingAssembly().Location;
        string program = Path.GetFileNameWithoutExtension(location);
        string folder = Environment.GetEnvironmentVariable("MOORKEEP_FAKE_DIR");
        if (string.IsNullOrEmpty(folder)) folder = Path.GetDirectoryName(location);
        Record(folder, program, args);
        if (program.Equals("wt", StringComparison.OrdinalIgnoreCase)) return 0;

        var scenario = ReadScenario(folder);
        string sessionsFile = Path.Combine(folder, "sessions.json");

        if (args.Length == 1 && args[0] == "--version")
        {
            Console.WriteLine(Get(scenario, "version", "9.8.7 (Claude Code)"));
            return 0;
        }

        if (args.Length >= 2 && args[0] == "agents" && args[1] == "--json")
        {
            string mode = Get(scenario, "list", "supported");
            if (mode == "hang") { Thread.Sleep(30000); return 0; }
            if (mode == "unsupported") { Console.Error.WriteLine("error: unknown option '--json'"); return 1; }
            if (mode == "garbage") { Console.WriteLine("3 agents"); return 0; }
            if (mode == "no-all" && args.Length > 2) { Console.Error.WriteLine("error: unknown option '--all'"); return 1; }
            Console.OutputEncoding = new UTF8Encoding(false);
            Console.WriteLine(File.Exists(sessionsFile) ? File.ReadAllText(sessionsFile, Encoding.UTF8) : "[]");
            return 0;
        }

        if (args.Length == 1 && args[0] == "agents")
        {
            Show(scenario, "agentText", "FAKE AGENT VIEW");
            return int.Parse(Get(scenario, "agentsExit", "0"));
        }

        Show(scenario, "sessionText", "FAKE SESSION");
        if (Get(scenario, "interactive", "exit") == "wait")
        {
            Console.WriteLine("FAKE WAITING");
            Thread.Sleep(30000);
        }
        string after = Path.Combine(folder, "after.json");
        if (File.Exists(after))
        {
            long now = (long)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalMilliseconds;
            string cwd = Environment.CurrentDirectory.Replace("\\", "\\\\");
            string text = File.ReadAllText(after, Encoding.UTF8)
                .Replace("__NOW__", now.ToString())
                .Replace("__OLD__", (now - 600000).ToString())
                .Replace("__CWD__", cwd);
            File.WriteAllText(sessionsFile, text, new UTF8Encoding(false));
            File.Delete(after);
        }
        return int.Parse(Get(scenario, "interactiveExit", "0"));
    }
}
