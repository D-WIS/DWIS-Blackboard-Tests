// The conformance suite (M4.5, Tests #23; R-MOD-3, Appendix H.5): runnable checks of the behaviour the clients
// depend on, against any Blackboard endpoint. tools/conformance/README.md says how to run it from its image
// (digiwells/dwis.blackboard.conformance, M6.7) and what "Blackboard API 2 compatible" means: every check passes.
//
//   dotnet run --project tools/conformance -- --endpoint opc.tcp://host:48030 [--manifests DIR] [--manifest FILE]...
//                                             [--report-json FILE] [--report FILE]
//                                             [--certificate FILE --key FILE --trust FILE --user NAME --password-file FILE]
//                                             [--second-user NAME --second-password-file FILE]
//
// Against a production profile (M5.9, specification section 7): --certificate and --key name the suite's own application
// certificate as a PEM pair (the process must hold it in its trusted store), --trust the deployment certificate the
// suite accepts as the server's, --user and --password-file the user name and the file with its password; the suite
// then takes the best SignAndEncrypt endpoint. Without them it connects as the lab profile allows: no security, anonymous.
// --second-user and --second-password-file (M6.6, T-SEC-3) name a second user of the endpoint, not bound to the suite's
// own provider "Conformance" in its providers file: C-13 checks that it is refused the suite's manifest and variables;
// without them C-13 is skipped with a SKIP line. C-14 (Update of the suite's own manifest) and C-15 (the registered
// query's diff on the remove) came with M6.7; the suite's own manifest is deleted last, its query still registered.
//
// --manifests names a folder with one folder per manifest (manifest.json and, when there is one, expected-report.json
// whose "status" 400 says the service refuses it, and a 5xx that the service itself fails on it, so the manifest is
// skipped with a SKIP line), as fixtures/manifests/library; --manifest adds one file. The
// suite's own small manifest is always used, for the diff check. Each check prints one line, PASS or FAIL with the
// reason; the JSON report lists them all. Exit code 0 when every check passed, 1 otherwise, 2 for a usage error.
using System.Globalization;
using System.Text.Json;
using DWIS.Blackboard.Conformance;

string? endpoint = null;
string? manifestsFolder = null;
var manifestFiles = new List<string>();
string? reportJson = null;
string? reportText = null;
string? certificateFile = null;
string? keyFile = null;
string? trustFile = null;
string? user = null;
string? passwordFile = null;
string? secondUser = null;
string? secondPasswordFile = null;
for (var i = 0; i < args.Length; i++)
{
    switch (args[i])
    {
        case "--endpoint": endpoint = args[++i]; break;
        case "--certificate": certificateFile = args[++i]; break;
        case "--key": keyFile = args[++i]; break;
        case "--trust": trustFile = args[++i]; break;
        case "--user": user = args[++i]; break;
        case "--password-file": passwordFile = args[++i]; break;
        case "--second-user": secondUser = args[++i]; break;
        case "--second-password-file": secondPasswordFile = args[++i]; break;
        case "--manifests": manifestsFolder = args[++i]; break;
        case "--manifest": manifestFiles.Add(args[++i]); break;
        case "--report-json": reportJson = args[++i]; break;
        case "--report": reportText = args[++i]; break;
        case "--help" or "-h":
            Console.WriteLine("dotnet run --project tools/conformance -- --endpoint opc.tcp://host:48030 [--manifests DIR] [--manifest FILE]... [--report-json FILE] [--report FILE] [--certificate FILE --key FILE --trust FILE --user NAME --password-file FILE] [--second-user NAME --second-password-file FILE]");
            return 0;
        default:
            Console.Error.WriteLine($"unknown option {args[i]}");
            return 2;
    }
}
if (endpoint is null)
{
    Console.Error.WriteLine("--endpoint is required");
    return 2;
}
var credentialOptions = new[] { certificateFile, keyFile, trustFile, user, passwordFile };
if (credentialOptions.Any(o => o is not null) && credentialOptions.Any(o => o is null))
{
    Console.Error.WriteLine("--certificate, --key, --trust, --user and --password-file go together");
    return 2;
}
var credentials = certificateFile is null ? null : Credentials.Load(certificateFile, keyFile!, trustFile!, user!, passwordFile!);
if ((secondUser is null) != (secondPasswordFile is null))
{
    Console.Error.WriteLine("--second-user and --second-password-file go together");
    return 2;
}
if (secondUser is not null && credentials is null)
{
    Console.Error.WriteLine("--second-user needs the credentials (--certificate, --key, --trust, --user and --password-file): a lab endpoint has no users");
    return 2;
}
var second = secondUser is null ? null : credentials!.AsUser(secondUser, secondPasswordFile!);
string endpointUrl = endpoint;

var manifests = new List<ManifestCase>();
if (manifestsFolder is not null)
{
    foreach (var folder in Directory.GetDirectories(manifestsFolder).OrderBy(f => f, StringComparer.Ordinal))
    {
        var file = Path.Combine(folder, "manifest.json");
        if (!File.Exists(file))
        {
            continue;
        }
        var expected = Path.Combine(folder, "expected-report.json");
        var expectedStatus = File.Exists(expected) && JsonDocument.Parse(File.ReadAllText(expected)).RootElement.TryGetProperty("status", out var status) ? status.GetInt32() : 200;
        if (expectedStatus >= 500)
        {
            // The semantic service itself fails on this manifest today (a bug its repository tracks); the endpoint has nothing to prove with it.
            Console.WriteLine($"SKIP  {Path.GetFileName(folder)}: the semantic service fails on it today (expected-report.json status {expectedStatus})");
            continue;
        }
        manifests.Add(new ManifestCase(Path.GetFileName(folder), File.ReadAllText(file), expectedStatus >= 400));
    }
}
foreach (var file in manifestFiles)
{
    manifests.Add(new ManifestCase(Path.GetFileName(file), File.ReadAllText(file), false));
}

var lines = new List<string>();
void Print(Check check)
{
    var line = check.Skipped ? $"SKIP  {check.Id} {check.Name}: {check.Reason}" : check.Passed ? $"PASS  {check.Id} {check.Name} ({check.Ms} ms)" : $"FAIL  {check.Id} {check.Name}: {check.Reason} ({check.Ms} ms)";
    Console.WriteLine(line);
    lines.Add(line);
}

var ranAt = DateTime.UtcNow;
Console.WriteLine($"conformance suite against {endpoint}{(credentials is null ? " (no security, anonymous)" : $" (SignAndEncrypt, user {credentials.User}{(second is null ? "" : $", second user {second.User}")})")}, {manifests.Count} manifest(s) plus the suite's own, {ranAt:yyyy-MM-dd HH:mm:ss} UTC");
bool passed;
IReadOnlyList<Check> checks;
try
{
    using var blackboard = Blackboard.Connect(endpoint, credentials);
    var suite = new Suite(blackboard, manifests, Print, second is null ? null : () => Blackboard.Connect(endpointUrl, second));
    passed = suite.Run();
    checks = suite.Checks;
}
catch (Exception e)
{
    var failed = new Check("C-00", "the endpoint answers", false, e.GetType().Name + ": " + e.Message, 0);
    Print(failed);
    passed = false;
    checks = [failed];
}
var summary = $"{checks.Count(c => c.Passed && !c.Skipped)} passed, {checks.Count(c => !c.Passed)} failed, {checks.Count(c => c.Skipped)} skipped";
Console.WriteLine(passed ? $"conformance: every check passed ({summary})" : $"conformance: FAILED ({summary})");
lines.Add(summary);

if (reportJson is not null)
{
    var report = new { endpoint, ranAt = ranAt.ToString("o", CultureInfo.InvariantCulture), passed = checks.Count(c => c.Passed && !c.Skipped), failed = checks.Count(c => !c.Passed), skipped = checks.Count(c => c.Skipped), checks };
    Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(reportJson))!);
    File.WriteAllText(reportJson, JsonSerializer.Serialize(report, new JsonSerializerOptions { WriteIndented = true, PropertyNamingPolicy = JsonNamingPolicy.CamelCase }));
}
if (reportText is not null)
{
    Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(reportText))!);
    File.WriteAllLines(reportText, lines);
}
return passed ? 0 : 1;
