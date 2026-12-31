using System.Threading.Channels;

namespace SandboxServer.Services;

public sealed record PushJob(string IpaId, int Attempt);

public sealed record PushState(string IpaId, string Status, int Attempts, string? Detail, DateTimeOffset UpdatedAt);

/// <summary>
/// Serialises installs to the Apple TV. atvloadly pairs one device at a time, so
/// jobs run one after another with a bounded retry.
/// </summary>
public sealed class PushQueue : BackgroundService
{
    private const int MaxAttempts = 3;

    private readonly Channel<PushJob> _channel = Channel.CreateUnbounded<PushJob>();
    private readonly Dictionary<string, PushState> _states = new();
    private readonly object _gate = new();
    private readonly Storage _storage;
    private readonly AtvloadlyClient _client;
    private readonly ILogger<PushQueue> _log;
    private readonly string _publicBaseUrl;

    public PushQueue(Storage storage, AtvloadlyClient client, IConfiguration config, ILogger<PushQueue> log)
    {
        _storage = storage;
        _client = client;
        _log = log;
        _publicBaseUrl = (config["PublicBaseUrl"] ?? "http://127.0.0.1:5099").TrimEnd('/');
    }

    public bool Enqueue(string ipaId)
    {
        if (_storage.FindIpa(ipaId) is null) return false;

        lock (_gate)
        {
            _states[ipaId] = new PushState(ipaId, "queued", 0, null, DateTimeOffset.UtcNow);
        }
        return _channel.Writer.TryWrite(new PushJob(ipaId, 1));
    }

    public IReadOnlyList<PushState> Snapshot()
    {
        lock (_gate) return _states.Values.OrderBy(state => state.UpdatedAt).ToArray();
    }

    public PushState? Find(string ipaId)
    {
        lock (_gate) return _states.TryGetValue(ipaId, out var state) ? state : null;
    }

    private void Set(string ipaId, string status, int attempts, string? detail)
    {
        lock (_gate)
        {
            _states[ipaId] = new PushState(ipaId, status, attempts, detail, DateTimeOffset.UtcNow);
        }
        _storage.UpdateIpaStatus(ipaId, status, detail);
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await foreach (var job in _channel.Reader.ReadAllAsync(stoppingToken))
        {
            var record = _storage.FindIpa(job.IpaId);
            if (record is null)
            {
                Set(job.IpaId, "failed", job.Attempt, "ipa disappeared from storage");
                continue;
            }

            var path = _storage.IpaPath(record);
            if (path is null)
            {
                Set(job.IpaId, "failed", job.Attempt, "ipa file missing on disk");
                continue;
            }

            Set(job.IpaId, "pushing", job.Attempt, null);
            var ipaUrl = $"{_publicBaseUrl}/api/ipa/{record.Id}/download.ipa";
            var (ok, detail) = await _client.InstallAsync(ipaUrl, stoppingToken);

            if (ok)
            {
                Set(job.IpaId, "installed", job.Attempt, detail);
                continue;
            }

            if (job.Attempt >= MaxAttempts)
            {
                Set(job.IpaId, "failed", job.Attempt, detail);
                continue;
            }

            _log.LogInformation("retrying push for {IpaId} after: {Detail}", job.IpaId, detail);
            Set(job.IpaId, "retrying", job.Attempt, detail);
            await Task.Delay(TimeSpan.FromSeconds(5 * job.Attempt), stoppingToken);
            await _channel.Writer.WriteAsync(new PushJob(job.IpaId, job.Attempt + 1), stoppingToken);
        }
    }
}
