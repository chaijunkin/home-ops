"""LiteLLM custom pre-call hook for keyword-triggered model routing.

Supported keywords (case-insensitive, stripped before forwarding):
  /uncensored   or !uncensored   -> qwen4-35b-a3b-uncensored
  /uncensored38 or !uncensored38 -> qwen3.8-flash-next-uncensored
  /qwen4        or !qwen4        -> qwen4-35b-a3b
  /qwen38       or !qwen38       -> qwen3.8-flash-next
  /nemochonk    or !nemochonk    -> nemochonk-nano
  /glimmer      or !glimmer      -> muse-glimmer-1.5
  /normal       or !normal       -> keeps the originally requested model (resets thread stickiness)

Multi-turn chats scan user messages from newest to oldest so the most recent
keyword in a thread stays sticky without swapping models on every turn.
"""

import re
from typing import Literal, Optional, Union

from litellm.integrations.custom_logger import CustomLogger
from litellm.proxy.proxy_server import DualCache, UserAPIKeyAuth

KEYWORD_MODELS: dict[str, Optional[str]] = {
    "uncensored": "qwen4-35b-a3b-uncensored",
    "uncensored38": "qwen3.8-flash-next-uncensored",
    "qwen4": "qwen4-35b-a3b",
    "qwen38": "qwen3.8-flash-next",
    "nemochonk": "nemochonk-nano",
    "glimmer": "muse-glimmer-1.5",
    "normal": None,
}
TRIGGER_RE = re.compile(
    r"(?:^|\s)[/!](" + "|".join(KEYWORD_MODELS.keys()) + r")(?=\s|$)",
    re.IGNORECASE,
)


def _extract_and_strip(text: str) -> tuple[Optional[str], bool, str]:
    matches = list(TRIGGER_RE.finditer(text))
    if not matches:
        return None, False, text
    chosen_key = matches[-1].group(1).lower()
    cleaned = TRIGGER_RE.sub(" ", text)
    cleaned = re.sub(r"[ \t]{2,}", " ", cleaned).strip()
    return chosen_key, True, cleaned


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

        chosen_key: Optional[str] = None
        messages = data.get("messages")
        if isinstance(messages, list):
            for msg in reversed(messages):
                if not isinstance(msg, dict) or msg.get("role") != "user":
                    continue
                content = msg.get("content")
                if isinstance(content, str):
                    key, hit, cleaned = _extract_and_strip(content)
                    if hit:
                        msg["content"] = cleaned
                        if chosen_key is None:
                            chosen_key = key
                elif isinstance(content, list):
                    for part in content:
                        if isinstance(part, dict) and part.get("type") == "text" and isinstance(part.get("text"), str):
                            key, hit, cleaned = _extract_and_strip(part["text"])
                            if hit:
                                part["text"] = cleaned
                                if chosen_key is None:
                                    chosen_key = key

        if chosen_key is None and isinstance(data.get("prompt"), str):
            key, hit, cleaned = _extract_and_strip(data["prompt"])
            if hit:
                data["prompt"] = cleaned
                chosen_key = key

        if chosen_key is None and isinstance(data.get("input"), str):
            key, hit, cleaned = _extract_and_strip(data["input"])
            if hit:
                data["input"] = cleaned
                chosen_key = key

        if chosen_key is not None:
            target = KEYWORD_MODELS[chosen_key]
            if target is not None:
                data["model"] = target

        return data


keyword_router_instance = KeywordModelRouter()
