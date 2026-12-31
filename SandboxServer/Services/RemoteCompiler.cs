using System.Diagnostics;
using System.Text;

namespace SandboxServer.Services;

public sealed record CompileResult(bool Ok, byte[]? Wasm, string Output);

/// <summary>
/// Compiles C to WebAssembly on a remote host over SSH. The sandbox cannot load an
/// unsigned Mach-O, so a compiled app is built for wasm32 and run by the WebAssembly
/// engine inside the single installed host app.
/// </summary>
public sealed class RemoteCompiler
{
    private readonly ILogger<RemoteCompiler> _log;
    private readonly string _host;
    private readonly string _port;
    private readonly string _user;
    private readonly string _key;
    private readonly string _clangPath;
    private readonly bool _enabled;

    public RemoteCompiler(IConfiguration config, ILogger<RemoteCompiler> log)
    {
        _log = log;
        _host = config["Compiler:Host"] ?? string.Empty;
        _port = config["Compiler:Port"] ?? "22";
        _user = config["Compiler:User"] ?? "ubuntu";
        _key = config["Compiler:Key"] ?? string.Empty;
        _clangPath = config["Compiler:ClangPath"] ?? "clang";
        _enabled = !string.IsNullOrWhiteSpace(_host) && !string.IsNullOrWhiteSpace(_key);
    }

    public bool Enabled => _enabled;

    public async Task<CompileResult> CompileAsync(string source, CancellationToken ct)
    {
        if (!_enabled)
        {
            return new CompileResult(false, null, "no remote compiler configured");
        }

        var remote = $"mkdir -p /tmp/sbx && cat > /tmp/sbx/app.c && " +
                     $"{_clangPath} --target=wasm32 -O2 -nostdlib -Wl,--no-entry -Wl,--export-all " +
                     $"-o /tmp/sbx/app.wasm /tmp/sbx/app.c && base64 -w0 /tmp/sbx/app.wasm";

        var startInfo = new ProcessStartInfo("ssh")
        {
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false
        };
        startInfo.ArgumentList.Add("-o");
        startInfo.ArgumentList.Add("BatchMode=yes");
        startInfo.ArgumentList.Add("-o");
        startInfo.ArgumentList.Add("ConnectTimeout=20");
        startInfo.ArgumentList.Add("-p");
        startInfo.ArgumentList.Add(_port);
        startInfo.ArgumentList.Add("-i");
        startInfo.ArgumentList.Add(_key);
        startInfo.ArgumentList.Add($"{_user}@{_host}");
        startInfo.ArgumentList.Add(remote);

        try
        {
            using var process = Process.Start(startInfo);
            if (process is null)
            {
                return new CompileResult(false, null, "could not start ssh");
            }

            await process.StandardInput.WriteAsync(source);
            process.StandardInput.Close();

            var stdoutTask = process.StandardOutput.ReadToEndAsync(ct);
            var stderrTask = process.StandardError.ReadToEndAsync(ct);
            await process.WaitForExitAsync(ct);
            var stdout = await stdoutTask;
            var stderr = await stderrTask;

            if (process.ExitCode != 0)
            {
                return new CompileResult(false, null, Truncate(stderr));
            }

            var payload = stdout.Trim();
            if (payload.Length == 0)
            {
                return new CompileResult(false, null, "compiler produced no output");
            }

            var wasm = Convert.FromBase64String(payload);
            if (wasm.Length < 8 || wasm[0] != 0x00 || wasm[1] != 0x61 || wasm[2] != 0x73 || wasm[3] != 0x6d)
            {
                return new CompileResult(false, null, "output is not a wasm module");
            }

            return new CompileResult(true, wasm, $"compiled {wasm.Length} bytes");
        }
        catch (Exception ex)
        {
            _log.LogWarning(ex, "remote compile failed");
            return new CompileResult(false, null, ex.Message);
        }
    }

    private static string Truncate(string value) =>
        value.Length <= 600 ? value : value[..600] + "…";
}
