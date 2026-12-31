using System.Net.Http.Json;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace SandboxServer.Services;

/// <summary>
/// Talks to a running atvloadly over its MCP endpoint at /mcp. atvloadly has no
/// REST install route (the web UI installs over a WebSocket), so installation goes
/// through the install_app MCP tool, which takes a download URL for the IPA.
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
    private readonly string? _accountId;
    private readonly string? _deviceId;
    private readonly SemaphoreSlim _sessionGate = new(1, 1);
    private string? _sessionId;
    private int _nextId = 10;

    public AtvloadlyClient(HttpClient http, IConfiguration config, ILogger<AtvloadlyClient> log)
    {
        _http = http;
        _log = log;
        _installTool = config["Atvloadly:InstallTool"] ?? "install_app";
        _accountId = config["Atvloadly:AccountId"];
        _deviceId = config["Atvloadly:DeviceId"];

        var baseUrl = config["Atvloadly:BaseUrl"] ?? "http://localhost:5533";
        _http.BaseAddress = new Uri(baseUrl.TrimEnd('/') + "/");
        _http.Timeout = TimeSpan.FromMinutes(10);
    }

    public async Task<(bool Ok, string Detail)> HealthAsync(CancellationToken ct)
    {
        try
        {
            using var response = await _http.GetAsync("healthcheck", ct);
            var body = await response.Content.ReadAsStringAsync(ct);
            return (response.IsSuccessStatusCode, Truncate(body));
        }
        catch (Exception ex)
        {
            return (false, ex.Message);
        }
    }

    public async Task<(bool Ok, string Detail)> InstallAsync(string ipaUrl, CancellationToken ct)
    {
        var arguments = new Dictionary<string, object> { ["ipa_url"] = ipaUrl };
        if (!string.IsNullOrWhiteSpace(_accountId)) arguments["account_id"] = _accountId;
        if (!string.IsNullOrWhiteSpace(_deviceId)) arguments["device_id"] = _deviceId;

        var payload = new
        {
            jsonrpc = "2.0",
            id = Interlocked.Increment(ref _nextId),
            method = "tools/call",
            @params = new { name = _installTool, arguments }
        };

        try
        {
            var (ok, body) = await SendAsync(payload, ct);
            if (!ok)
            {
                return (false, body);
            }

            using var document = JsonDocument.Parse(body);
            var root = document.RootElement;
            if (root.TryGetProperty("error", out var error))
            {
                return (false, Truncate(error.ToString()));
            }
            if (root.TryGetProperty("result", out var result) &&
                result.TryGetProperty("isError", out var isError) &&
                isError.ValueKind == JsonValueKind.True)
            {
                return (false, Truncate(result.ToString()));
            }
            return (true, Truncate(result.ToString()));
        }
        catch (Exception ex)
        {
            _log.LogWarning(ex, "atvloadly install call failed");
            return (false, ex.Message);
        }
    }

    /// <summary>
    /// Sends one JSON-RPC request, opening an MCP session first and reopening it
    /// once if the server reports the session is gone.
    /// </summary>
    private async Task<(bool Ok, string Body)> SendAsync(object payload, CancellationToken ct)
    {
        for (var attempt = 0; attempt < 2; attempt++)
        {
            var session = await EnsureSessionAsync(force: attempt > 0, ct);
            if (session is null)
            {
                return (false, "could not open an MCP session with atvloadly");
            }

            using var request = new HttpRequestMessage(HttpMethod.Post, "mcp")
            {
                Content = JsonContent.Create(payload, options: Json)
            };
            request.Headers.Add("Accept", "application/json, text/event-stream");
            request.Headers.Add("Mcp-Session-Id", session);

            using var response = await _http.SendAsync(request, ct);
            var body = await response.Content.ReadAsStringAsync(ct);

            if (response.StatusCode is System.Net.HttpStatusCode.NotFound or System.Net.HttpStatusCode.BadRequest &&
                body.Contains("session", StringComparison.OrdinalIgnoreCase))
            {
                continue;
            }

            if (!response.IsSuccessStatusCode)
            {
                return (false, $"HTTP {(int)response.StatusCode}: {Truncate(body)}");
            }

            return (true, ExtractData(body));
        }

        return (false, "atvloadly rejected the MCP session twice");
    }

    private async Task<string?> EnsureSessionAsync(bool force, CancellationToken ct)
    {
        await _sessionGate.WaitAsync(ct);
        try
        {
            if (!force && _sessionId is not null)
            {
                return _sessionId;
            }

            var init = new
            {
                jsonrpc = "2.0",
                id = 1,
                method = "initialize",
                @params = new
                {
                    protocolVersion = "2024-11-05",
                    capabilities = new { },
                    clientInfo = new { name = "tvsandbox-server", version = "1.0" }
                }
            };

            using var request = new HttpRequestMessage(HttpMethod.Post, "mcp")
            {
                Content = JsonContent.Create(init, options: Json)
            };
            request.Headers.Add("Accept", "application/json, text/event-stream");

            using var response = await _http.SendAsync(request, ct);
            if (!response.IsSuccessStatusCode)
            {
                _sessionId = null;
                return null;
            }

            if (!response.Headers.TryGetValues("Mcp-Session-Id", out var values))
            {
                _sessionId = null;
                return null;
            }

            var session = values.FirstOrDefault();
            if (string.IsNullOrWhiteSpace(session))
            {
                _sessionId = null;
                return null;
            }

            using var notify = new HttpRequestMessage(HttpMethod.Post, "mcp")
            {
                Content = JsonContent.Create(new { jsonrpc = "2.0", method = "notifications/initialized" }, options: Json)
            };
            notify.Headers.Add("Accept", "application/json, text/event-stream");
            notify.Headers.Add("Mcp-Session-Id", session);
            using var notifyResponse = await _http.SendAsync(notify, ct);

            _sessionId = session;
            return session;
        }
        finally
        {
            _sessionGate.Release();
        }
    }

    /// <summary>
    /// MCP answers as server-sent events; the JSON-RPC payload is the data line.
    /// </summary>
    private static string ExtractData(string body)
    {
        foreach (var line in body.Split('\n'))
        {
            var trimmed = line.Trim();
            if (trimmed.StartsWith("data: ", StringComparison.Ordinal))
            {
                return trimmed[6..];
            }
        }
        return body;
    }

    private static string Truncate(string value) =>
        value.Length <= 400 ? value : value[..400] + "…";
}
