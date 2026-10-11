#!/usr/bin/env bash
# =============================================================================
#  _providers.sh — named API presets. Each is a one-line shortcut for the generic
#  anthropic-compat / openai-generic engines: `ENGINE=<preset>` (or `--engine <preset>`)
#  resolves to the right base URL + default model + key env, so you don't have to set
#  ANTHROPIC_BASE_URL / OAI_BASE_URL by hand. Fill just that provider's key in .env.
#
#  Underscore-prefixed → NOT an engine profile; engines.sh sources it and rc2_engine_list
#  hides it. Add a provider = add one `case` line (no new file needed).
#
#  Row format:  kind | base_url | default_model | key_env
#    kind=anthropic → runs the claude binary against an Anthropic-compatible endpoint (lossless:
#                     hooks + Task sub-agents intact). kind=openai → runs qwen-code against an
#                     OpenAI-compatible endpoint (native adapter: inline roles, reactive guard).
# =============================================================================

# rc2_provider_lookup <id> — print "kind|base|model|key_env" for a known preset, else return 1.
rc2_provider_lookup() {
  case "$1" in
    # ── OpenAI-compatible (via qwen-code / openai-generic) ──────────────────────
    openrouter) echo "openai|https://openrouter.ai/api/v1|qwen/qwen-2.5-coder-32b-instruct|OPENROUTER_API_KEY" ;;
    deepseek)   echo "openai|https://api.deepseek.com/v1|deepseek-chat|DEEPSEEK_API_KEY" ;;
    dashscope)  echo "openai|https://dashscope-intl.aliyuncs.com/compatible-mode/v1|qwen3-coder-plus|DASHSCOPE_API_KEY" ;;
    groq)       echo "openai|https://api.groq.com/openai/v1|moonshotai/kimi-k2-instruct|GROQ_API_KEY" ;;
    together)   echo "openai|https://api.together.xyz/v1|Qwen/Qwen2.5-Coder-32B-Instruct|TOGETHER_API_KEY" ;;
    mistral)    echo "openai|https://api.mistral.ai/v1|codestral-latest|MISTRAL_API_KEY" ;;
    ollama)     echo "openai|http://localhost:11434/v1|qwen2.5-coder:7b|OLLAMA_API_KEY" ;;
    # ── Anthropic-compatible (via the claude binary — lossless) ─────────────────
    kimi|moonshot) echo "anthropic|https://api.moonshot.ai/anthropic|kimi-k2-0905-preview|MOONSHOT_API_KEY" ;;
    *) return 1 ;;
  esac
}

# rc2_provider_list — space-separated preset ids (for help/usage text).
rc2_provider_list() { echo "openrouter deepseek dashscope groq together mistral ollama kimi moonshot"; }
