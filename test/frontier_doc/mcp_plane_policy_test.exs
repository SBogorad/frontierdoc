defmodule FrontierDoc.Security.McpPlanePolicyTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.Security.McpPlanePolicy

  @meta %{
    timestamp_utc: "2026-12-01T00:00:00Z",
    key_id: "ed25519_mcp_gateway_v66",
    source_ref: "urn:frontierdoc:mcp:test",
    chain_merkle_root: String.duplicate("a", 64)
  }

  @base_ctx %{
    owner_permissions: ["doc:read", "doc:draft", "erp:read", "erp:saga_write", "repo:patch"],
    agent_scope: ["doc:read", "doc:draft", "erp:read", "erp:saga_write", "repo:patch"],
    caller_permissions: ["doc:read", "doc:draft", "erp:read", "erp:saga_write", "repo:patch"],
    role_limit: 500_000,
    supervisor_limit: 400_000,
    agent_auto_sign_limit: 250_000
  }

  test "1. OMCP allows business read/draft within dynamic 3-factor limit" do
    req = %{
      plane: :omcp,
      tool_name: "draft_document",
      actor_agent_id: "secretary_01",
      caller_id: "user_42",
      required_permission: "doc:draft",
      amount: 200_000
    }

    assert {:ok, res} = McpPlanePolicy.authorize_tool_call(req, @base_ctx, @meta)
    assert res.verdict == :allow
    assert res.effective_limit == 250_000
  end

  test "2. OMCP blocks cross-plane escalation to PMCP tool (modify schema/code)" do
    req = %{
      plane: :omcp,
      tool_name: "update_ontology_schema",
      actor_agent_id: "secretary_01",
      caller_id: "user_42",
      required_permission: "repo:patch"
    }

    assert {:error, %{code: "MCP_PLANE_VIOLATION", reason: :cross_plane_escalation, details: %{siem_event: siem}}} =
             McpPlanePolicy.authorize_tool_call(req, @base_ctx, @meta)

    assert siem.schema_version == "siem_event_v1"
    assert siem.rule_id == "MCP_PLANE_VIOLATION"
  end

  test "3. PMCP blocks business data write / ERP writeback" do
    req = %{
      plane: :pmcp,
      tool_name: "execute_action_saga",
      actor_agent_id: "dev_agent_01",
      caller_id: "eng_07",
      required_permission: "erp:saga_write"
    }

    assert {:error, %{code: "MCP_PLANE_VIOLATION", reason: :dev_agent_business_write_forbidden}} =
             McpPlanePolicy.authorize_tool_call(req, @base_ctx, @meta)
  end

  test "4. PMCP allows repo patch within dev plane" do
    req = %{
      plane: :pmcp,
      tool_name: "propose_code_patch",
      actor_agent_id: "dev_agent_01",
      caller_id: "eng_07",
      required_permission: "repo:patch"
    }

    assert {:ok, %{verdict: :allow, plane: :pmcp}} =
             McpPlanePolicy.authorize_tool_call(req, @base_ctx, @meta)
  end

  test "5. Human-only signing tool is unconditionally blocked with SIGNATORY_NOT_HUMAN" do
    req = %{
      plane: :omcp,
      tool_name: "sign_document_qualified",
      actor_agent_id: "secretary_01",
      caller_id: "user_42",
      required_permission: "doc:draft"
    }

    assert {:error, %{code: "SIGNATORY_NOT_HUMAN", reason: :signatory_not_human}} =
             McpPlanePolicy.authorize_tool_call(req, @base_ctx, @meta)
  end

  test "6. Agentic Segregation of Duties blocks self-approval" do
    req = %{
      plane: :omcp,
      tool_name: "route_exception",
      actor_agent_id: "secretary_01",
      caller_id: "user_42",
      creator_agent_id: "secretary_01",
      requires_sod: true,
      required_permission: "doc:draft"
    }

    assert {:error, %{code: "MCP_SOD_CONFLICT", reason: :agentic_sod_self_approval}} =
             McpPlanePolicy.authorize_tool_call(req, @base_ctx, @meta)
  end

  test "7. Three-factor intersection blocks privilege escalation when caller lacks permission" do
    ctx = Map.put(@base_ctx, :caller_permissions, ["doc:read"])

    req = %{
      plane: :omcp,
      tool_name: "draft_document",
      actor_agent_id: "secretary_01",
      caller_id: "intern_01",
      required_permission: "doc:draft"
    }

    assert {:error, %{code: "MCP_THREE_FACTOR_DENIED", reason: :permission_not_in_intersection}} =
             McpPlanePolicy.authorize_tool_call(req, ctx, @meta)
  end

  test "8. Missing agent_auto_sign_limit falls back to 100_000 and blocks 150_000" do
    ctx = Map.put(@base_ctx, :agent_auto_sign_limit, nil)

    req = %{
      plane: :omcp,
      tool_name: "draft_document",
      actor_agent_id: "secretary_02",
      caller_id: "user_42",
      required_permission: "doc:draft",
      amount: 150_000
    }

    assert {:error, %{code: "MCP_AGENT_LIMIT_EXCEEDED", details: %{effective_limit: 100_000}}} =
             McpPlanePolicy.authorize_tool_call(req, ctx, @meta)
  end

  test "9. External ERP/1C target defaults to read_only and blocks writeback" do
    req = %{
      plane: :omcp,
      tool_name: "execute_action_saga",
      actor_agent_id: "secretary_01",
      caller_id: "user_42",
      required_permission: "erp:saga_write",
      external_target: true,
      external_mode: :read_only
    }

    assert {:error, %{code: "MCP_EXTERNAL_WRITE_DISABLED", reason: :external_source_read_only}} =
             McpPlanePolicy.authorize_tool_call(req, @base_ctx, @meta)
  end

  test "10. Saga writeback requires both idempotency_key and compensation_handler" do
    req = %{
      plane: :omcp,
      tool_name: "execute_action_saga",
      actor_agent_id: "secretary_01",
      caller_id: "user_42",
      required_permission: "erp:saga_write",
      external_target: true,
      external_mode: :saga_writeback,
      idempotency_key: "guid-001",
      compensation_handler: nil
    }

    assert {:error, %{code: "MCP_SAGA_CONTRACT_INCOMPLETE"}} =
             McpPlanePolicy.authorize_tool_call(req, @base_ctx, @meta)
  end

  test "11. Saga writeback passes when idempotency_key and compensation_handler are set" do
    req = %{
      plane: :omcp,
      tool_name: "execute_action_saga",
      actor_agent_id: "secretary_01",
      caller_id: "user_42",
      required_permission: "erp:saga_write",
      external_target: true,
      external_mode: :saga_writeback,
      idempotency_key: "guid-001",
      compensation_handler: "erp_revert_budget_reservation/1",
      amount: 50_000
    }

    assert {:ok, %{verdict: :allow, decision_audit_envelope: env}} =
             McpPlanePolicy.authorize_tool_call(req, @base_ctx, @meta)

    assert env.schema_version == "mcp_decision_audit_v1"
  end

  test "12. Unknown tool is rejected fail-closed" do
    req = %{
      plane: :omcp,
      tool_name: "raw_sql_exec",
      actor_agent_id: "secretary_01",
      caller_id: "user_42",
      required_permission: "doc:read"
    }

    assert {:error, %{code: "MCP_TOOL_NOT_ALLOWLISTED"}} =
             McpPlanePolicy.authorize_tool_call(req, @base_ctx, @meta)
  end

  test "13. Explicit default_agent_auto_sign_limit from config/policy_limits.json overrides fallback" do
    ctx =
      @base_ctx
      |> Map.put(:agent_auto_sign_limit, nil)
      |> Map.put(:default_agent_auto_sign_limit, 75_000)

    req = %{
      plane: :omcp,
      tool_name: "draft_document",
      actor_agent_id: "secretary_03",
      caller_id: "user_42",
      required_permission: "doc:draft",
      amount: 80_000
    }

    assert {:error, %{code: "MCP_AGENT_LIMIT_EXCEEDED", details: %{effective_limit: 75_000}}} =
             McpPlanePolicy.authorize_tool_call(req, ctx, @meta)
  end
end
