using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using LanBridge;

void Check(bool ok,string what) { if(!ok) throw new Exception(what); }
void Rejected(Action work, string what)
{
    try { work(); } catch(InvalidDataException) {return;}
    throw new Exception("Unexpectedly accepted: " + what);
}
string source = Path.Combine(args[0], "profile-v3.json");
string tmp = Path.Combine(args[1], "windows-roundtrip.json");
var validator = new ProfileValidator(Path.Combine(args[1], OperatingSystem.IsWindows() ? "lanbridge.exe" : "lanbridge"));
System.Collections.Generic.List<Entry> Import(string[] files, Entry[] existing) => Store.Import(files, existing, validator);
var sample = Import([source], []).Single();
var p = sample.Profile;
if (args.Length > 2)
{
    Check(Import([args[2]], []).Single().Profile == p, "Swift → Windows roundtrip");
    Console.WriteLine("PASS: Swift → Windows v3 fields preserved.");
    return;
}
Check(!sample.Remember && sample.NeedsPassword(null), "new password requirement");
var kept = sample with { Remember = true };
Check(kept.NeedsPassword(null) && !kept.NeedsPassword(kept), "saved password reuse");
foreach(var other in new [] {p with {Host="other.example.org"},p with {Port="444"},p with {User="other"},
    p with {Hub="other"},p with {Pin=""}})
    Check((kept with {Profile=other}).NeedsPassword(kept), "credential reuse across identities");
Check(!(kept with {Profile=p with {Name="Renamed"}}).NeedsPassword(kept), "rename invalidated password");
Check(kept.Edit(p with {Name="Renamed",Pin=""}, true).Target == kept.Target, "edit dropped the saved pin");
Check(kept.Edit(p with {Port="8443"}, true).Profile.Pin == "", "new endpoint kept the pin");
var system = kept with {Profile=p with {Pin=""}, SystemTrust=true};
Check(system.Edit(p, true).SystemTrust && !system.Edit(p with {Host="new.example.org"}, true).SystemTrust,
    "system trust not scoped to endpoint");
Rejected(() => p.Request(""), "empty password");
var password = " space / 中文 " + Guid.NewGuid() + " ";
using(var request = JsonDocument.Parse(p.Request(password)))
{
    var root = request.RootElement;
    Check(root.GetProperty("password").GetString()==password && root.GetProperty("server").GetString()=="vpn.example.org:443", "password or endpoint changed");
    Check(root.GetProperty("intranet_networks").GetArrayLength()==2 && root.GetProperty("intranet_domains")[1].GetString()=="lab.example" &&
        !root.TryGetProperty("default_gateway",out _),"request scope");
}
foreach(var bad in new [] {"0.0.0.0/0","10.2.1.0/8","172.32.0.0/12","::/0","192.168.0.0/15","198.51.100.3/32"})
    Rejected(() => validator.Validate([(p with {InsideNetworks=bad}).Checked()]), bad);
foreach(var bad in new [] {".","*.example.org","*.com","https://corp.example","10.9.8.7"})
    Rejected(() => validator.Validate([(p with {InsideDomains=bad}).Checked()]),bad);
Store.Export(tmp,[kept]);
var again = Import([tmp],[]).Single();
Check(again.Profile==p && again.Id!=kept.Id && !again.Remember,"portable round trip");
var json = File.ReadAllText(tmp);
Check(!json.Contains("password",StringComparison.OrdinalIgnoreCase) && !json.Contains("remember") && !json.Contains(kept.Id.ToString()), "local secrets exported");
Check(Import([source, source], [again]).Count==0,"duplicate import");
Check(Import([source], [sample with {Profile=p with {User="conflict"}}]).Single().Profile.Name.EndsWith("（2）"),"title conflict");
var altered = JsonNode.Parse(json)!;
var legacy=Path.Combine(args[1], "legacy-test.json");
try {
    altered["version"]=2;var row=altered["profiles"]![0]!;row["rememberPassword"]=true;row["default_gateway"]=true;row["id"]=kept.Id.ToString();
    File.WriteAllText(legacy,altered.ToJsonString()); var old=Import([legacy],[]).Single();
    Check(old.Profile.InsideNetworks==null && old.Profile.InsideDomains==null && !old.Remember && old.Id!=kept.Id,"legacy policy leaked");
    altered["version"]=4;File.WriteAllText(legacy,altered.ToJsonString());
    Rejected(()=>Import([source,legacy],[]), "mixed batch with unknown schema");
} finally {File.Delete(legacy);}
Console.WriteLine("PASS: Windows core — required passwords, identity isolation, private routes, scoped DNS, v2 migration and v3 roundtrip.");

await new ConnectionTests().Verify(sample);
var cases = JsonNode.Parse(File.ReadAllText(Path.Combine(args[0], "validation.json")))!.AsArray();
foreach (var test in cases)
{
    var data = JsonNode.Parse(json)!;
    var field = test!["field"]!.GetValue<string>();
    data["profiles"]![0]![field] = test["value"]!.GetValue<string>();
    try {
        File.WriteAllText(legacy, data.ToJsonString());
        if (test["valid"]!.GetValue<bool>()) Check(Import([legacy], []).Count == 1, field);
        else Rejected(() => Import([legacy], []), field);
    } finally {File.Delete(legacy);}
}
Console.WriteLine($"PASS: Windows import — {cases.Count} shared validation cases.");
