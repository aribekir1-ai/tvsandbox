using System.Text.Json;
using System.Text.RegularExpressions;

namespace SandboxServer.Services;

public sealed record BundleFileDto(string Path, string Encoding, string Data);

public sealed record BundleDto(ManifestDto Manifest, BundleFileDto[] Files);

public sealed record BundleUploadResult(bool Ok, BundleDto? Bundle, string[] Errors, string Sha256, int Bytes);

/// <summary>
/// Mirrors TVSandbox/Services/BundleInstaller.swift and Models/AppManifest.swift.
/// A bundle that fails here would be rejected by the app, so it is refused at upload.
/// </summary>
public static partial class BundleValidator
{
    public const int MaxBundleBytes = 32 * 1024 * 1024;
    public const int MaxFiles = 512;
    public const int MaxFileBytes = 8 * 1024 * 1024;
    public const int ApiVersion = 1;

    private static readonly JsonSerializerOptions Json = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        PropertyNameCaseInsensitive = true
    };

    [GeneratedRegex("^[a-z0-9][a-z0-9-]{2,47}$")]
    private static partial Regex Identifier();

    [GeneratedRegex("^[0-9]+\\.[0-9]+\\.[0-9]+$")]
    private static partial Regex Version();

    public static BundleUploadResult Validate(byte[] payload)
    {
        var errors = new List<string>();

        if (payload.Length > MaxBundleBytes)
        {
            return new BundleUploadResult(false, null, new[] { $"bundle is {payload.Length} bytes, over the {MaxBundleBytes} byte limit" }, string.Empty, payload.Length);
        }

        var sha = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(payload)).ToLowerInvariant();

        BundleDto? bundle;
        try
        {
            bundle = JsonSerializer.Deserialize<BundleDto>(payload, Json);
        }
        catch (JsonException ex)
        {
            return new BundleUploadResult(false, null, new[] { $"bundle is not readable: {ex.Message}" }, sha, payload.Length);
        }

        if (bundle?.Manifest is null || bundle.Files is null)
        {
            return new BundleUploadResult(false, null, new[] { "bundle needs a manifest and a files array" }, sha, payload.Length);
        }

        var manifest = bundle.Manifest;

        if (!Identifier().IsMatch(manifest.Id ?? string.Empty))
        {
            errors.Add($"app id \"{manifest.Id}\" must be 3-48 characters of a-z, 0-9 and hyphen, starting with a letter or digit");
        }

        var name = (manifest.Name ?? string.Empty).Trim();
        if (name.Length is 0 or > 64)
        {
            errors.Add("app name must be 1-64 characters");
        }

        if (!Version().IsMatch(manifest.Version ?? string.Empty))
        {
            errors.Add($"version \"{manifest.Version}\" must look like 1.2.3");
        }

        if (!IsSafeRelativePath(manifest.Entry) || !manifest.Entry!.EndsWith(".js", StringComparison.OrdinalIgnoreCase))
        {
            errors.Add($"entry \"{manifest.Entry}\" must be a relative .js path inside the bundle");
        }

        var permissions = manifest.Permissions ?? Array.Empty<string>();
        var seenPermissions = new HashSet<string>(StringComparer.Ordinal);
        foreach (var permission in permissions)
        {
            if (!seenPermissions.Add(permission))
            {
                errors.Add($"permission \"{permission}\" is listed twice");
            }
            if (!Enum.TryParse<Permission>(permission, ignoreCase: false, out _))
            {
                errors.Add($"permission \"{permission}\" is not one of network, storage, media, notify");
            }
        }

        if (manifest.MinRuntime < 1 || manifest.MinRuntime > ApiVersion)
        {
            errors.Add($"app needs runtime {manifest.MinRuntime} but this sandbox provides {ApiVersion}");
        }

        if (bundle.Files.Length > MaxFiles)
        {
            errors.Add($"bundle has {bundle.Files.Length} files, over the {MaxFiles} limit");
        }

        var paths = new HashSet<string>(StringComparer.Ordinal);
        foreach (var file in bundle.Files)
        {
            if (!IsSafeRelativePath(file.Path))
            {
                errors.Add($"unsafe path \"{file.Path}\"");
                continue;
            }
            if (!paths.Add(file.Path))
            {
                errors.Add($"duplicate path \"{file.Path}\"");
            }
            if (file.Encoding is not ("utf8" or "base64"))
            {
                errors.Add($"unknown encoding \"{file.Encoding}\" for {file.Path}");
                continue;
            }
            if (file.Encoding == "base64")
            {
                try
                {
                    if (Convert.FromBase64String(file.Data).Length > MaxFileBytes)
                    {
                        errors.Add($"file {file.Path} is over the {MaxFileBytes} byte limit");
                    }
                }
                catch (FormatException)
                {
                    errors.Add($"bad base64 in {file.Path}");
                }
            }
        }

        if (manifest.Entry is not null && !paths.Contains(manifest.Entry))
        {
            errors.Add($"entry point {manifest.Entry} is missing from the bundle");
        }

        return errors.Count == 0
            ? new BundleUploadResult(true, bundle, Array.Empty<string>(), sha, payload.Length)
            : new BundleUploadResult(false, null, errors.ToArray(), sha, payload.Length);
    }

    public static bool IsSafeRelativePath(string? value)
    {
        if (string.IsNullOrEmpty(value) || value.Length > 200) return false;
        if (value.StartsWith('/') || value.StartsWith('~')) return false;
        if (value.Contains('\\') || value.Contains('\0') || value.Contains(':')) return false;
        var segments = value.Split('/');
        return segments.Length > 0 && segments.All(segment => segment.Length > 0 && segment != "." && segment != "..");
    }

    private enum Permission
    {
        network,
        storage,
        media,
        notify
    }
}
