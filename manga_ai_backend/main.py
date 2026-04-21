from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
import requests
import json
import re

app = FastAPI()

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

OLLAMA_URL = "http://localhost:11434/api/chat"
MODEL_NAME = "qwen2.5:3b"
JIKAN_MANGA_URL = "https://api.jikan.moe/v4/manga"


class RecommendRequest(BaseModel):
    genre: str
    mood: str
    theme: str = ""
    content_type: str = "manga"  # manga, manhwa, manhua, any


class ChatRequest(BaseModel):
    prompt: str


def build_search_query(genre: str, mood: str, theme: str) -> str:
    parts = []

    if genre.strip():
        parts.append(genre.strip())

    if theme.strip():
        parts.append(theme.strip())

    if not parts and mood.strip():
        parts.append(mood.strip())

    if not parts:
        parts.append("popular")

    return " ".join(parts)


def fetch_jikan_candidates(
    genre: str,
    mood: str,
    theme: str,
    content_type: str,
    limit: int = 10,
    search_override: str = ""
):
    query = search_override.strip() if search_override.strip() else build_search_query(genre, mood, theme)

    params = {
        "q": query,
        "limit": limit,
        "sfw": "true",
        "order_by": "score",
        "sort": "desc",
    }

    try:
        response = requests.get(JIKAN_MANGA_URL, params=params, timeout=30)

        if response.status_code != 200:
            raise HTTPException(
                status_code=500,
                detail=f"Jikan error {response.status_code}: {response.text}"
            )

        raw_items = response.json().get("data", [])

    except requests.exceptions.RequestException as e:
        raise HTTPException(status_code=500, detail=f"Jikan connection error: {str(e)}")

    normalized_type = content_type.strip().lower()
    candidates = []

    for item in raw_items:
        item_type = (item.get("type") or "").strip().lower()

        if normalized_type != "any" and item_type != normalized_type:
            continue

        genres_list = [g.get("name", "") for g in item.get("genres", [])]
        themes_list = [t.get("name", "") for t in item.get("themes", [])]
        demographics_list = [d.get("name", "") for d in item.get("demographics", [])]

        candidates.append({
            "mal_id": item.get("mal_id"),
            "title": item.get("title"),
            "type": item.get("type"),
            "score": item.get("score"),
            "status": item.get("status"),
            "chapters": item.get("chapters"),
            "synopsis": item.get("synopsis") or "",
            "genres": genres_list,
            "themes": themes_list,
            "demographics": demographics_list,
            "image_url": ((item.get("images") or {}).get("jpg") or {}).get("image_url"),
            "jikan_url": item.get("url"),
        })

    if not candidates:
        for item in raw_items[:5]:
            genres_list = [g.get("name", "") for g in item.get("genres", [])]
            themes_list = [t.get("name", "") for t in item.get("themes", [])]
            demographics_list = [d.get("name", "") for d in item.get("demographics", [])]

            candidates.append({
                "mal_id": item.get("mal_id"),
                "title": item.get("title"),
                "type": item.get("type"),
                "score": item.get("score"),
                "status": item.get("status"),
                "chapters": item.get("chapters"),
                "synopsis": item.get("synopsis") or "",
                "genres": genres_list,
                "themes": themes_list,
                "demographics": demographics_list,
                "image_url": ((item.get("images") or {}).get("jpg") or {}).get("image_url"),
                "jikan_url": item.get("url"),
            })

    return candidates[:8]


def extract_prompt_details(user_prompt: str):
    payload = {
        "model": MODEL_NAME,
        "messages": [
            {
                "role": "system",
                "content": (
                    "Extract manga recommendation intent from the user message. "
                    "Return VALID JSON only using this exact format: "
                    '{"search_query":"","genre":"","mood":"","theme":"","content_type":"any"} '
                    "Rules: "
                    "1. content_type must be only one of: manga, manhwa, manhua, any. "
                    "2. If the user says manga or manhua together, use any. "
                    "3. If a specific title is mentioned, put a short search-friendly phrase in search_query. "
                    "4. Keep fields short. "
                    "5. Do not add explanation outside JSON."
                )
            },
            {
                "role": "user",
                "content": user_prompt
            }
        ],
        "stream": False
    }

    fallback = {
        "search_query": "",
        "genre": "",
        "mood": "",
        "theme": user_prompt,
        "content_type": "any"
    }

    try:
        response = requests.post(OLLAMA_URL, json=payload, timeout=60)

        if response.status_code != 200:
            return fallback

        data = response.json()
        content = data["message"]["content"].strip()

        match = re.search(r"\{.*\}", content, re.DOTALL)
        if not match:
            return fallback

        parsed = json.loads(match.group(0))

        return {
            "search_query": parsed.get("search_query", ""),
            "genre": parsed.get("genre", ""),
            "mood": parsed.get("mood", ""),
            "theme": parsed.get("theme", ""),
            "content_type": parsed.get("content_type", "any") or "any"
        }

    except Exception:
        return fallback


def rank_with_ollama(
    candidates,
    genre: str,
    mood: str,
    theme: str,
    content_type: str,
    user_prompt: str = ""
):
    candidate_map = {str(item["mal_id"]): item for item in candidates}

    prompt = f"""
You are a manga recommendation assistant.

IMPORTANT RULES:
- Use ONLY the candidates given below.
- Do NOT invent titles.
- Choose exactly 3 recommendations.
- Return VALID JSON ONLY.
- Use this exact format:
{{
  "recommendations": [
    {{
      "mal_id": 123,
      "why_it_matches": "short explanation"
    }}
  ]
}}

User raw request:
{user_prompt}

User preferences:
- genre: {genre}
- mood: {mood}
- theme: {theme}
- content_type: {content_type}

Important explanation rules:
- Only use information that appears in the candidate fields.
- Do not claim a theme exists unless it is shown in genres, themes, or synopsis.
- Keep each explanation short and clear.

Candidate titles:
{json.dumps(candidates, ensure_ascii=False)}
""".strip()

    payload = {
        "model": MODEL_NAME,
        "messages": [
            {
                "role": "system",
                "content": "You rank real manga candidates and explain the best matches. Output JSON only."
            },
            {
                "role": "user",
                "content": prompt
            }
        ],
        "stream": False
    }

    try:
        response = requests.post(OLLAMA_URL, json=payload, timeout=120)

        if response.status_code != 200:
            raise Exception(f"Ollama error {response.status_code}: {response.text}")

        data = response.json()
        content = data["message"]["content"].strip()

        match = re.search(r"\{.*\}", content, re.DOTALL)
        if not match:
            raise Exception("No JSON object found in Ollama response.")

        parsed = json.loads(match.group(0))
        ranked = parsed.get("recommendations", [])

        results = []
        for item in ranked[:3]:
            mal_id = str(item.get("mal_id"))
            if mal_id not in candidate_map:
                continue

            original = candidate_map[mal_id]
            results.append({
                "mal_id": original["mal_id"],
                "title": original["title"],
                "type": original["type"],
                "score": original["score"],
                "status": original["status"],
                "chapters": original["chapters"],
                "genres": original["genres"],
                "themes": original["themes"],
                "demographics": original["demographics"],
                "image_url": original["image_url"],
                "jikan_url": original["jikan_url"],
                "why_it_matches": item.get(
                    "why_it_matches",
                    "Good match for your preferences."
                )
            })

        if results:
            return results

    except Exception:
        pass

    fallback = []
    for item in candidates[:3]:
        fallback.append({
            "mal_id": item["mal_id"],
            "title": item["title"],
            "type": item["type"],
            "score": item["score"],
            "status": item["status"],
            "chapters": item["chapters"],
            "genres": item["genres"],
            "themes": item["themes"],
            "demographics": item["demographics"],
            "image_url": item["image_url"],
            "jikan_url": item["jikan_url"],
            "why_it_matches": "This was selected from real Jikan results and appears relevant to your request."
        })

    return fallback


@app.get("/")
def root():
    return {"message": "Manga AI backend is running with Jikan + Ollama + Chat"}


@app.get("/test-jikan")
def test_jikan():
    candidates = fetch_jikan_candidates(
        genre="fantasy",
        mood="exciting",
        theme="isekai",
        content_type="manga"
    )
    return {
        "success": True,
        "count": len(candidates),
        "results": candidates[:3]
    }


@app.post("/recommend")
def recommend(data: RecommendRequest):
    candidates = fetch_jikan_candidates(
        genre=data.genre,
        mood=data.mood,
        theme=data.theme,
        content_type=data.content_type
    )

    if not candidates:
        return {
            "success": False,
            "message": "No Jikan results found.",
            "preferences": data.model_dump(),
            "results": []
        }

    ranked_results = rank_with_ollama(
        candidates=candidates,
        genre=data.genre,
        mood=data.mood,
        theme=data.theme,
        content_type=data.content_type
    )

    return {
        "success": True,
        "source": "jikan+ollama",
        "preferences": data.model_dump(),
        "candidate_count": len(candidates),
        "results": ranked_results
    }


@app.post("/chat")
def chat(data: ChatRequest):
    interpreted = extract_prompt_details(data.prompt)

    candidates = fetch_jikan_candidates(
        genre=interpreted["genre"],
        mood=interpreted["mood"],
        theme=interpreted["theme"],
        content_type=interpreted["content_type"],
        search_override=interpreted["search_query"]
    )

    if not candidates:
        return {
            "success": False,
            "message": "No recommendations found.",
            "user_prompt": data.prompt,
            "interpreted_preferences": interpreted,
            "results": []
        }

    ranked_results = rank_with_ollama(
        candidates=candidates,
        genre=interpreted["genre"],
        mood=interpreted["mood"],
        theme=interpreted["theme"],
        content_type=interpreted["content_type"],
        user_prompt=data.prompt
    )

    return {
        "success": True,
        "source": "chat+jikan+ollama",
        "user_prompt": data.prompt,
        "interpreted_preferences": interpreted,
        "assistant_message": "Here are some real manga recommendations based on your message.",
        "results": ranked_results
    }