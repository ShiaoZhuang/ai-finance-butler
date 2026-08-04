import Foundation

/// 生成层的 JSON Schema（draft-07），供 iOS 26 `MLXGuidedGeneration` 语法约束路径使用。
/// 与 `GeneratedLedgerResponse` 字段逐一对应；iOS 27 路径使用同一字段语义的 `@Generable` 类型。
enum LedgerGenerationJSONSchema {
    static let version = "1.0"

    static let value = """
    {
      "$schema": "http://json-schema.org/draft-07/schema#",
      "title": "GeneratedLedgerResponse",
      "type": "object",
      "properties": {
        "schema_version": { "type": "string", "const": "1.0" },
        "intent": { "type": "string", "enum": ["create", "update", "delete", "clarify", "no_action"] },
        "assistant_message": { "type": "string" },
        "overall_confidence": { "type": "number", "minimum": 0, "maximum": 1 },
        "requires_confirmation": { "type": "boolean" },
        "operations": {
          "type": "array",
          "items": { "$ref": "#/definitions/operation" }
        },
        "clarification_question": { "type": ["string", "null"] }
      },
      "required": ["intent"],
      "additionalProperties": false,
      "definitions": {
        "operation": {
          "type": "object",
          "properties": {
            "action": { "type": "string", "enum": ["create", "update", "delete"] },
            "target_transaction_id": { "type": ["string", "null"] },
            "type": { "type": ["string", "null"], "enum": ["expense", "income"] },
            "category_name": { "type": ["string", "null"] },
            "title": { "type": ["string", "null"] },
            "merchant": { "type": ["string", "null"] },
            "amount": { "type": ["string", "null"], "pattern": "^[0-9]+(\\\\.[0-9]{1,2})?$" },
            "currency": { "type": ["string", "null"] },
            "occurred_at": { "type": ["string", "null"] },
            "note": { "type": ["string", "null"] },
            "confidence": { "type": ["number", "null"], "minimum": 0, "maximum": 1 }
          },
          "required": ["action"],
          "additionalProperties": false
        }
      }
    }
    """
}
