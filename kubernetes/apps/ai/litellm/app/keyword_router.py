"""LiteLLM custom pre-call hook for keyword-triggered model routing.

When a user's prompt contains `/uncensored` or `!uncensored` (case-insensitive),
this hook strips the trigger token and routes the request to
`qwen3.8-flash-next-uncensored` (served on-demand via llama-swap on strix-halo).
"""

import re
from typing import Any, Literal, Optional, Union

from litellm.integrations.custom_logger import CustomLogger
from litellm.proxy.proxy_server import DualCache, UserAPIKeyAuth

UNCENSORED_MODEL = "qwen3.8-flash-next-uncensored"
TRIGGER_RE = re.compile(r"(?:^|\s)[/!]uncensored(?=\s|$)", re.IGNORECASE)


def _strip_trigger(text: str) -> tuple[bool, str]:
    if not TRIGGER_RE.search(text):
        return False, text
    cleaned = TRIGGER_RE.sub(" ", text)
    cleaned = re.sub(r"[ \t]{2,}", " ", cleaned).strip()
    return True, cleaned


class KeywordModelRouter(CustomLogger):
    async def async_pre_call_hook(
        self,
        user_api_key_dict: UserAPIKeyAuth,
        cache: DualCache,
        data: dict,
        call_type: Literal[
            "completion",
            "text_completion",
            "embeddings",
            "image_generation",
            "moderation",
            "audio_transcription",
            "pass_through_endpoint",
            "rerank",
            "responses",
        ],
    ) -> Optional[Union[Exception, str, dict]]:
        if not isinstance(data, dict):
            return data

        triggered = False
        messages = data.get("messages")
        if isinstance(messages, list):
            for msg in reversed(messages):
                if not isinstance(msg, dict) or msg.get("role") != "user":
                    continue
                content = msg.get("content")
                if isinstance(content, str):
                    hit, cleaned = _strip_trigger(content)
                    if hit:
                        msg["content"] = cleaned
                        triggered = True
                elif isinstance(content, list):
                    for part in content:
                        if isinstance(part, dict) and part.get("type") == "text" and isinstance(part.get("text"), str):
                            hit, cleaned = _strip_trigger(part["text"])
                            if hit:
                                part["text"] = cleaned
                                triggered = True
                break

        if not triggered and isinstance(data.get("prompt"), str):
            hit, cleaned = _strip_trigger(data["prompt"])
            if hit:
                data["prompt"] = cleaned
                triggered = True

        if not triggered and isinstance(data.get("input"), str):
            hit, cleaned = _strip_trigger(data["input"])
            if hit:
                data["input"] = cleaned
                triggered = True

        if triggered:
            data["model"] = UNCENSORED_MODEL

        return data


keyword_router_instance = KeywordModelRouter()
