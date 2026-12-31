using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace SandboxServer.Services;

public sealed record ManifestDto(
    string Id,
    string Name,
    string Version,
    string Entry,
    string[] Permissions,
    int MinRuntime,
    string? Summary);

public sealed record CatalogEntryDto(
    ManifestDto Manifest,
    string BundleUrl,
    string Sha256,
    int Bytes,
    string? Icon);

public sealed record CatalogDto(DateTimeOffset GeneratedAt, CatalogEntryDto[] Apps);

public sealed record BootstrapEntryDto(
    ManifestDto Manifest,
    string BundleUrl,
    string Sha256,
    int Bytes,
    string BundleBase64);

public sealed record BootstrapDto(DateTimeOffset GeneratedAt, BootstrapEntryDto[] Apps);

public sealed record IpaRecord(
    string Id,
    string FileName,
    string BundleId,
    long Bytes,
    string Sha256,
    DateTimeOffset UploadedAt,
    string Status,
    string? LastError);

public sealed class Storage
{
    private static readonly JsonSerializerOptions Json = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        WriteIndented = true
    };

    private readonly object _gate = new();
    private readonly List<IpaRecord> _ipas = new();

    public Storage(IHostEnvironment env)
    {
        Root = Path.Combine(env.ContentRootPath, "data");
        Bundles = Path.Combine(Root, "bundles");
        Ipas = Path.Combine(Root, "ipa");
        Seed = Path.Combine(env.ContentRootPath, "seed");

        Directory.CreateDirectory(Bundles);
        Directory.CreateDirectory(Ipas);
        SeedBundles();
        LoadIpas();
    }

    public string Root { get; }
    public string Bundles { get; }
    public string Ipas { get; }
    public string Seed { get; }

    private string IpaIndex => Path.Combine(Root, "ipa-index.json");

    private void SeedBundles()
    {
        if (!Directory.Exists(Seed)) return;

        foreach (var source in Directory.EnumerateFiles(Seed, "*.sbx.json"))
        {
            var name = Path.GetFileName(source);
            var destination = Path.Combine(Bundles, name);
            if (!File.Exists(destination))
            {
                File.Copy(source, destination);
            }
        }
    }

    private void LoadIpas()
    {
        if (!File.Exists(IpaIndex)) return;
        try
        {
            var loaded = JsonSerializer.Deserialize<List<IpaRecord>>(File.ReadAllText(IpaIndex), Json);
            if (loaded is not null) _ipas.AddRange(loaded);
        }
        catch (JsonException)
        {
            // A corrupt index is rebuilt from the files on disk.
        }
    }

    private void SaveIpas()
    {
        File.WriteAllText(IpaIndex, JsonSerializer.Serialize(_ipas, Json));
    }

    public IReadOnlyList<IpaRecord> ListIpas()
    {
        lock (_gate) return _ipas.ToArray();
    }

    public IpaRecord? FindIpa(string id)
    {
        lock (_gate) return _ipas.FirstOrDefault(record => record.Id == id);
    }

    public IpaRecord AddIpa(string fileName, string bundleId, byte[] payload)
    {
        var id = Guid.NewGuid().ToString("n")[..12];
        var safeName = Path.GetFileName(fileName);
        var path = Path.Combine(Ipas, $"{id}-{safeName}");
        File.WriteAllBytes(path, payload);

        var record = new IpaRecord(
            id,
            safeName,
            bundleId,
            payload.LongLength,
            Convert.ToHexString(SHA256.HashData(payload)).ToLowerInvariant(),
            DateTimeOffset.UtcNow,
            "stored",
            null);

        lock (_gate)
        {
            _ipas.Add(record);
            SaveIpas();
        }
        return record;
    }

    public IpaRecord? UpdateIpaStatus(string id, string status, string? error)
    {
        lock (_gate)
        {
            var index = _ipas.FindIndex(record => record.Id == id);
            if (index < 0) return null;
            _ipas[index] = _ipas[index] with { Status = status, LastError = error };
            SaveIpas();
            return _ipas[index];
        }
    }

    public string? IpaPath(IpaRecord record)
    {
        var path = Path.Combine(Ipas, $"{record.Id}-{record.FileName}");
        return File.Exists(path) ? path : null;
    }

    /// <summary>
    /// Stores a validated bundle so the next catalog fetch offers it. The file name
    /// is derived from the manifest, never from the uploaded file name.
    /// </summary>
    public string AddBundle(string id, string version, byte[] payload)
    {
        var path = Path.Combine(Bundles, $"{id}-{version}.sbx.json");
        File.WriteAllBytes(path, payload);
        return path;
    }

    public bool RemoveBundle(string id, string version)
    {
        var path = Path.Combine(Bundles, $"{id}-{version}.sbx.json");
        if (!File.Exists(path)) return false;
        File.Delete(path);
        return true;
    }

    public IReadOnlyList<string> ListBundleFiles() =>
        Directory.EnumerateFiles(Bundles, "*.sbx.json").OrderBy(f => f).ToArray();

    /// <summary>
    /// The catalog with every bundle inlined, so the app can install everything it
    /// is missing from a single request on launch.
    /// </summary>
    public BootstrapDto BuildBootstrap(Uri baseUri)
    {
        var apps = new List<BootstrapEntryDto>();

        foreach (var file in Directory.EnumerateFiles(Bundles, "*.sbx.json").OrderBy(f => f))
        {
            byte[] payload;
            ManifestDto? manifest;
            try
            {
                payload = File.ReadAllBytes(file);
                using var document = JsonDocument.Parse(payload);
                manifest = document.RootElement.GetProperty("manifest").Deserialize<ManifestDto>(Json);
            }
            catch (Exception)
            {
                continue;
            }

            if (manifest is null) continue;

            apps.Add(new BootstrapEntryDto(
                manifest,
                new Uri(baseUri, $"api/apps/{manifest.Id}/{manifest.Version}/bundle.sbx").ToString(),
                Convert.ToHexString(SHA256.HashData(payload)).ToLowerInvariant(),
                payload.Length,
                Convert.ToBase64String(payload)));
        }

        return new BootstrapDto(DateTimeOffset.UtcNow, apps.ToArray());
    }

    public CatalogDto BuildCatalog(Uri baseUri)
    {
        var apps = new List<CatalogEntryDto>();

        foreach (var file in Directory.EnumerateFiles(Bundles, "*.sbx.json").OrderBy(f => f))
        {
            byte[] payload;
            ManifestDto? manifest;
            try
            {
                payload = File.ReadAllBytes(file);
                using var document = JsonDocument.Parse(payload);
                manifest = document.RootElement.GetProperty("manifest").Deserialize<ManifestDto>(Json);
            }
            catch (Exception)
            {
                continue;
            }

            if (manifest is null) continue;

            var url = new Uri(baseUri, $"api/apps/{manifest.Id}/{manifest.Version}/bundle.sbx");
            apps.Add(new CatalogEntryDto(
                manifest,
                url.ToString(),
                Convert.ToHexString(SHA256.HashData(payload)).ToLowerInvariant(),
                payload.Length,
                null));
        }

        return new CatalogDto(DateTimeOffset.UtcNow, apps.ToArray());
    }
}
