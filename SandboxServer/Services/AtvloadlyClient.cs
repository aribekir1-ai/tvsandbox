using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace SandboxServer.Services;

/// <summary>
/// Talks to a running atvloadly instance. atvloadly publishes /healthcheck and an
/// MCP endpoint at /mcp; it has no documented REST upload route, so installation
/// goes through the MCP tool call.
/// </summary>
public sealed class AtvloadlyClient
{
    private static readonly JsonSerializerOptions Json = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };

    private readonly HttpClient _http;
    private readonly ILogger<AtvloadlyClient> _log;
    private readonly string _installTool;

    public AtvloadlyClient(HttpClient http, IConfiguration config, ILogger<AtvloadlyClient> log)
    {
        _http = http;
        _log = log;
        _installTool = config["Atvloadly:InstallTool"] ?? "install_app";
        var baseUrl = config["Atvloadly:BaseUrl"] ?? "http://localhost:5533";
        _http.BaseAddress = new Uri(baseUrl.TrimEnd('/') + "/");
        _http.Timeout = TimeSpan.FromMinutes(5);
    }

    public async Task<(bool Ok, string Detail)> HealthAsync(CancellationToken ct)
    {
        try
        {
            using var response = await _http.GetAsync("healthcheck", ct);
            return (response.IsSuccessStatusCode, $"HTTP {(int)response.StatusCode}");
        }
        catch (Exception ex)
        {
            return (false, ex.Message);
        }
    }

    public async Task<(bool Ok, string Detail)> InstallAsync(string ipaPath, CancellationToken ct)
    {
        var payload = new
        {
            jsonrpc = "2.0",
            id = 1,
            method = "tools/call",
            @params = new
            {
                name = _installTool,
                arguments = new { ipaPath }
            }
        };

        try
        {
            using var response = await _http.PostAsJsonAsync("mcp", payload, Json, ct);
            var body = await response.Content.ReadAsStringAsync(ct);
            if (!response.IsSuccessStatusCode)
            {
                return (false, $"HTTP {(int)response.StatusCode}: {Truncate(body)}");
            }

            using var document = JsonDocument.Parse(body);
            if (document.RootElement.TryGetProperty("error", out var error))
            {
                return (false, Truncate(error.ToString()));
            }
            return (true, Truncate(body));
        }
        catch (Exception ex)
        {
            _log.LogWarning(ex, "atvloadly install call failed");
            return (false, ex.Message);
        }
    }

    private static string Truncate(string value) =>
        value.Length <= 400 ? value : value[..400] + "…";
}
