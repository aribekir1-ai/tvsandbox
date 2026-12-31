using SandboxServer.Services;

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddSingleton<Storage>();
builder.Services.AddSingleton<RemoteCompiler>();
builder.Services.AddHttpClient<AtvloadlyClient>();
builder.Services.AddSingleton<PushQueue>();
builder.Services.AddHostedService(sp => sp.GetRequiredService<PushQueue>());
builder.Services.ConfigureHttpJsonOptions(options =>
{
    options.SerializerOptions.PropertyNamingPolicy = System.Text.Json.JsonNamingPolicy.CamelCase;
});

var app = builder.Build();

app.MapGet("/healthz", () => Results.Ok(new { status = "ok", at = DateTimeOffset.UtcNow }));

app.MapGet("/api/catalog", (HttpRequest request, Storage storage) =>
{
    var baseUri = new Uri($"{request.Scheme}://{request.Host}/");
    return Results.Ok(storage.BuildCatalog(baseUri));
});

app.MapGet("/api/bootstrap", (HttpRequest request, Storage storage) =>
{
    var baseUri = new Uri($"{request.Scheme}://{request.Host}/");
    return Results.Ok(storage.BuildBootstrap(baseUri));
});

app.MapGet("/api/apps/{id}/{version}/bundle.sbx", (string id, string version, Storage storage) =>
{
    var path = Path.Combine(storage.Bundles, $"{id}-{version}.sbx.json");
    if (!File.Exists(path))
    {
        path = Path.Combine(storage.Bundles, $"{id}.sbx.json");
    }
    return File.Exists(path)
        ? Results.File(path, "application/json", $"{id}-{version}.sbx")
        : Results.NotFound(new { error = "bundle not found", id, version });
});

app.MapGet("/api/ipa", (Storage storage) => Results.Ok(storage.ListIpas()));

app.MapPost("/api/bundles", async (HttpRequest request, Storage storage) =>
{
    byte[] payload;
    if (request.HasFormContentType)
    {
        var form = await request.ReadFormAsync();
        var file = form.Files.GetFile("bundle") ?? form.Files.FirstOrDefault();
        if (file is null || file.Length == 0)
        {
            return Results.BadRequest(new { error = "no bundle in the request" });
        }
        using var buffer = new MemoryStream();
        await file.CopyToAsync(buffer);
        payload = buffer.ToArray();
    }
    else
    {
        using var buffer = new MemoryStream();
        await request.Body.CopyToAsync(buffer);
        payload = buffer.ToArray();
    }

    if (payload.Length == 0)
    {
        return Results.BadRequest(new { error = "empty body" });
    }

    var result = BundleValidator.Validate(payload);
    if (!result.Ok || result.Bundle is null)
    {
        return Results.BadRequest(new { error = "bundle rejected", errors = result.Errors, sha256 = result.Sha256, bytes = result.Bytes });
    }

    var manifest = result.Bundle.Manifest;
    storage.AddBundle(manifest.Id, manifest.Version, payload);

    return Results.Created(
        $"/api/apps/{manifest.Id}/{manifest.Version}/bundle.sbx",
        new { manifest.Id, manifest.Version, manifest.Name, sha256 = result.Sha256, bytes = result.Bytes });
});

app.MapDelete("/api/bundles/{id}/{version}", (string id, string version, Storage storage) =>
    storage.RemoveBundle(id, version)
        ? Results.Ok(new { removed = true, id, version })
        : Results.NotFound(new { error = "bundle not found", id, version }));

app.MapPost("/api/compile", async (CompileRequest request, RemoteCompiler compiler, Storage storage, CancellationToken ct) =>
{
    if (!compiler.Enabled)
    {
        return Results.Problem("no remote compiler configured; set Compiler:Host and Compiler:Key", statusCode: 503);
    }
    if (string.IsNullOrWhiteSpace(request.Source))
    {
        return Results.BadRequest(new { error = "source is required" });
    }
    if (string.IsNullOrWhiteSpace(request.Id) || string.IsNullOrWhiteSpace(request.Name))
    {
        return Results.BadRequest(new { error = "id and name are required" });
    }

    var compiled = await compiler.CompileAsync(request.Source, ct);
    if (!compiled.Ok || compiled.Wasm is null)
    {
        return Results.BadRequest(new { error = "compile failed", detail = compiled.Output });
    }

    var bundle = BundleFactory.FromCompiledModule(request, compiled.Wasm);
    var payload = System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(bundle, BundleFactory.JsonOptions);
    var result = BundleValidator.Validate(payload);
    if (!result.Ok)
    {
        return Results.BadRequest(new { error = "generated bundle rejected", errors = result.Errors });
    }

    storage.AddBundle(request.Id, request.Version, payload);
    return Results.Created(
        $"/api/apps/{request.Id}/{request.Version}/bundle.sbx",
        new { request.Id, request.Version, request.Name, wasmBytes = compiled.Wasm.Length, bundleBytes = payload.Length, sha256 = result.Sha256 });
});

app.MapGet("/api/ipa/{id}/download.ipa", (string id, Storage storage) =>
{
    if (storage.FindIpa(id) is not { } record)
    {
        return Results.NotFound(new { error = "unknown ipa", id });
    }
    var path = storage.IpaPath(record);
    return path is null
        ? Results.NotFound(new { error = "ipa file missing on disk", id })
        : Results.File(path, "application/octet-stream", record.FileName);
});

app.MapPost("/api/ipa", async (HttpRequest request, Storage storage, PushQueue queue) =>
{
    if (!request.HasFormContentType)
    {
        return Results.BadRequest(new { error = "expected multipart/form-data" });
    }

    var form = await request.ReadFormAsync();
    var file = form.Files.GetFile("ipa") ?? form.Files.FirstOrDefault();
    if (file is null || file.Length == 0)
    {
        return Results.BadRequest(new { error = "no ipa in the request" });
    }

    if (!file.FileName.EndsWith(".ipa", StringComparison.OrdinalIgnoreCase))
    {
        return Results.BadRequest(new { error = "file must end in .ipa" });
    }

    using var buffer = new MemoryStream();
    await file.CopyToAsync(buffer);
    var bundleId = form["bundleId"].FirstOrDefault() ?? "unknown";
    var record = storage.AddIpa(file.FileName, bundleId, buffer.ToArray());

    var pushNow = form["push"].FirstOrDefault();
    if (pushNow is "1" or "true")
    {
        queue.Enqueue(record.Id);
    }

    return Results.Created($"/api/ipa/{record.Id}", record);
});

app.MapPost("/api/ipa/{id}/push", (string id, Storage storage, PushQueue queue) =>
{
    if (storage.FindIpa(id) is null)
    {
        return Results.NotFound(new { error = "unknown ipa", id });
    }
    return queue.Enqueue(id)
        ? Results.Accepted($"/api/push/{id}", queue.Find(id))
        : Results.Problem("could not enqueue the push");
});

app.MapGet("/api/push", (PushQueue queue) => Results.Ok(queue.Snapshot()));

app.MapGet("/api/push/{id}", (string id, PushQueue queue) =>
    queue.Find(id) is { } state ? Results.Ok(state) : Results.NotFound(new { error = "no push for that ipa" }));

app.Run();
