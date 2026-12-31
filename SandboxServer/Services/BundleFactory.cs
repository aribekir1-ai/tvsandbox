using System.Text.Json;
using System.Text.Json.Serialization;

namespace SandboxServer.Services;

public sealed record CompileRequest(
    string Id,
    string Name,
    string Version,
    string Source,
    string? Summary);

/// <summary>
/// Wraps a compiled wasm module in a bundle whose entry script loads it and renders
/// the exported functions, so a compiled app behaves like any other sandbox app.
/// </summary>
public static class BundleFactory
{
    public static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };

    public static object FromCompiledModule(CompileRequest request, byte[] wasm)
    {
        var entry = """
        var mod = loadWasm('assets/app.wasm');
        var names = Object.keys(mod).filter(function (k) { return typeof mod[k] === 'function'; });
        var state = { line: 'exports: ' + names.join(', ') };

        function render() {
          var rows = [{ type: 'text', text: '__NAME__', size: 56, weight: 'bold' },
                      { type: 'text', text: 'compiled to wasm32 and run inside the sandbox', size: 22, color: '#8e8e93' }];
          for (var i = 0; i < names.length; i++) {
            var fn = mod[names[i]];
            var shown = 'call';
            try {
              if (fn.length === 0) { shown = String(fn()); }
              else if (fn.length === 1) { shown = String(fn(10)); }
              else if (fn.length === 2) { shown = String(fn(6, 7)); }
            } catch (e) { shown = 'needs args'; }
            rows.push({ type: 'text', text: names[i] + '(' + (fn.length ? '…' : '') + ') = ' + shown, size: 28 });
          }
          rows.push({ type: 'text', text: state.line, size: 22, color: '#7ee787' });
          return { type: 'vstack', spacing: 20, children: rows };
        }

        function handle(id) { state.line = 'pressed ' + id; }
        """.Replace("__NAME__", request.Name);

        return new
        {
            manifest = new
            {
                id = request.Id,
                name = request.Name,
                version = request.Version,
                entry = "main.js",
                permissions = Array.Empty<string>(),
                minRuntime = 1,
                summary = request.Summary ?? "compiled from C on the remote build host"
            },
            files = new object[]
            {
                new { path = "main.js", encoding = "utf8", data = entry },
                new { path = "assets/app.wasm", encoding = "base64", data = Convert.ToBase64String(wasm) }
            }
        };
    }
}
