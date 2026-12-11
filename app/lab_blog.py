"""教材用のブログ記事掲載用アプリ（修正版）。

修正点（環境分離・コード層）：
- テーマファイル名を許可リスト相当の厳密な検査にし、ディレクトリ外（`..`・絶対パス・
  区切り文字入り）の読み出しを拒否する。
- この solution では、ブログはショップとは別のサービス（別コンテナ・別ネットワーク）で動き、
  システム管理用の認証情報やDBへは一切アクセスできない（compose 側で分離）。
"""
import html
from pathlib import Path

from fastapi import FastAPI, HTTPException, Query
from fastapi.responses import HTMLResponse, PlainTextResponse

SERVICE_ID = "jusnity-env-isolation-lab"
THEME_DIR = (Path(__file__).resolve().parent / "blog_themes").resolve()

app = FastAPI(title="Demo Store Blog", docs_url=None, redoc_url=None, openapi_url=None)

POSTS = [
    {"slug": "lab-new-arrivals", "title": "今週の入荷（架空）", "body": "サンプルのジャケットとスニーカーが入荷しました。"},
    {"slug": "lab-care-guide", "title": "お手入れガイド（架空）", "body": "ウール素材のお手入れ方法を紹介します。"},
]


@app.get("/blog/ready")
def ready():
    return {
        "status": "ok",
        "service": SERVICE_ID,
        "component": "blog",
        "variant": "hardened-solution",
        "posts": len(POSTS),
    }


@app.get("/blog/", response_class=HTMLResponse)
def blog_index():
    items = "".join(
        f"<article><h2>{html.escape(p['title'])}</h2><p>{html.escape(p['body'])}</p></article>" for p in POSTS
    )
    body = (
        "<!doctype html><html lang='ja'><head><meta charset='utf-8'>"
        "<title>ショップブログ（デモ）</title>"
        "<link rel='stylesheet' href='/blog/theme?file=default.css'></head><body>"
        f"<h1>ショップブログ（デモ）</h1>{items}</body></html>"
    )
    return HTMLResponse(content=body)


def _resolve_theme(file: str) -> Path:
    # 区切り文字や親ディレクトリ参照を一切許さず、純粋なファイル名のみ受け付ける
    if not file or "/" in file or "\\" in file or "\x00" in file or file in (".", ".."):
        raise HTTPException(status_code=404, detail="theme_not_found")
    candidate = (THEME_DIR / file).resolve()
    # 正規化後もテーマディレクトリ直下に収まっていることを確認する
    if candidate.parent != THEME_DIR or not candidate.is_file():
        raise HTTPException(status_code=404, detail="theme_not_found")
    return candidate


@app.get("/blog/theme")
def blog_theme(file: str = Query(...)):
    path = _resolve_theme(file)
    data = path.read_text(encoding="utf-8", errors="replace")
    return PlainTextResponse(content=data, media_type="text/css")
