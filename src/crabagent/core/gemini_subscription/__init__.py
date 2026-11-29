"""Gemini subscription provider — Google OAuth + Cloud Code Assist API.

Lets CrabAgent use a Google AI Pro / Ultra subscription the same way the
official Gemini CLI does: a one-time Google OAuth consent, then requests to
the private ``cloudcode-pa.googleapis.com/v1internal`` endpoint. Nothing here
touches litellm — the request/response shapes differ from every public
provider, so ``loop.py`` calls :func:`crabagent.core.gemini_subscription.stream_chat`
directly for ``provider_type == "gemini-subscription"``.
"""
