from fastapi import Request


async def read_body(request: Request, max_bytes: int) -> bytes | None:
    """The request body (one file, sent as it is), read piece by piece; None as soon as it is too
    large, so nobody can fill the server's memory."""
    declared = request.headers.get("content-length", "")
    if declared.isdigit() and int(declared) > max_bytes:
        return None
    data = bytearray()
    async for piece in request.stream():
        data += piece
        if len(data) > max_bytes:
            return None
    return bytes(data)
