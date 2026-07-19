# Backend Proxy

客户端直连 DeepSeek 只适合个人开发。正式发布时，供应商长期 API Key 只能放在服务端 Secret Manager，iOS 端使用短期用户令牌访问自有代理。

## 最小接口

`POST /v1/ledger/interpret`

请求头：

```http
Authorization: Bearer <short-lived-user-token>
Content-Type: application/json
Idempotency-Key: <clientRequestID UUID>
```

请求体：

```json
{
  "prompt_version": "ledger-json-1.0",
  "schema_version": "1.0",
  "input": "午饭32",
  "now": "2026-07-19T12:30:00+08:00",
  "time_zone": "Asia/Shanghai",
  "locale": "zh_CN",
  "currency": "CNY",
  "categories": [],
  "recent_transactions": []
}
```

成功响应直接返回 `AgentResponseDTO` 等价 JSON。错误统一返回：

```json
{
  "error": {
    "code": "provider_unavailable",
    "message": "AI 服务暂时不可用",
    "retryable": true,
    "request_id": "opaque-server-id"
  }
}
```

## 服务端责任

- 验证短期令牌、速率限制、请求体大小和 JSON schema。
- 以 Idempotency-Key 缓存同一请求的结果；不替客户端写账。
- 注入 DeepSeek Key，固定允许的 upstream host/model，禁止 SSRF。
- 超时、429/5xx 有限重试并尊重 `Retry-After`。
- 日志只保留随机 request ID、prompt/schema 版本、延迟、状态码；默认不记录 input、recent_transactions 或模型原文。
- 对异常流量、越权和密钥轮换建立审计告警。

## 明确不做

- 不相信客户端上传的身份字段。
- 不把 DeepSeek Key 返回给客户端。
- 不保存 chain-of-thought。
- 不允许模型或代理直接操作用户账本；最终验证和 SwiftData 写入仍在受控客户端仓储完成。
