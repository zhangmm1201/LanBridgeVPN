using System.Text.Json;

namespace LanBridge;

internal sealed record ServiceFailure(string Code, string Message)
{
    public static string MessageFrom(string payload)
    {
        if (!payload.StartsWith('{')) return payload; // Older services sent plain text.
        try
        {
            var error = JsonSerializer.Deserialize<ServiceFailure>(payload, JsonSerializerOptions.Web);
            if (!string.IsNullOrWhiteSpace(error?.Message)) return error.Message;
        }
        catch (JsonException) { }
        return "网络服务返回了无效的错误信息。";
    }
}
