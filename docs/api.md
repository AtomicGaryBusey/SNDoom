# SNDoom REST API Reference

## Overview

SNDoom exposes a Scripted REST API for leaderboard management and session keepalive. All endpoints require authentication via session cookie or `X-UserToken` header.

**Base URL:** `https://<instance>/api/sndoom/sndoom_api`

**Authentication:** All requests must include one of:
- Session cookie (automatic for same-origin browser requests with `credentials: 'same-origin'`)
- `X-UserToken` header with a valid CSRF token (obtained from `gs.getSessionToken()` server-side)
- Basic Auth (`Authorization: Basic <base64>`) for external tools like curl

## Endpoints

### GET /health

Session keepalive and health check. Called by the bootstrap JS every 15 minutes to prevent the ServiceNow session from timing out.

**Request:**
```
GET /api/sndoom/sndoom_api/health
```

**Response (200):**
```json
{
  "result": {
    "status": "ok",
    "game": "SNDoom",
    "engine": "Dwasm/PrBoomX"
  }
}
```

**Example:**
```bash
curl -u admin:pass https://<instance>/api/sndoom/sndoom_api/health
```

---

### GET /leaderboard

Retrieve top scores, optionally filtered by level.

**Request:**
```
GET /api/sndoom/sndoom_api/leaderboard?level=E1M1&limit=10
```

**Query Parameters:**

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `level` | string | (all levels) | Filter by level identifier (e.g., `E1M1`) |
| `limit` | integer | 10 | Maximum number of scores to return |

**Response (200):**
```json
{
  "result": {
    "status": "ok",
    "count": 3,
    "scores": [
      {
        "player_name": "Doomguy",
        "level": "E1M1",
        "kills": 42,
        "secrets": 3,
        "difficulty": "Hurt Me Plenty",
        "completion_time": 180,
        "score": 5700,
        "created": "2026-03-23 20:15:00"
      },
      {
        "player_name": "Phobos",
        "level": "E1M1",
        "kills": 38,
        "secrets": 1,
        "difficulty": "Ultra-Violence",
        "completion_time": 210,
        "score": 3880,
        "created": "2026-03-23 21:30:00"
      }
    ]
  }
}
```

Scores are sorted by `u_score` descending (highest first).

**Examples:**
```bash
# All scores (top 10)
curl -u admin:pass https://<instance>/api/sndoom/sndoom_api/leaderboard

# Top 5 for E1M1
curl -u admin:pass "https://<instance>/api/sndoom/sndoom_api/leaderboard?level=E1M1&limit=5"

# All scores for E1M3
curl -u admin:pass "https://<instance>/api/sndoom/sndoom_api/leaderboard?level=E1M3"
```

---

### POST /leaderboard

Submit a new score.

**Request:**
```
POST /api/sndoom/sndoom_api/leaderboard
Content-Type: application/json
```

**Request Body:**

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `player_name` | string | No | Display name (default: "Anonymous") |
| `level` | string | No | Level identifier, e.g., "E1M1" (default: "Unknown") |
| `kills` | integer | No | Enemy kill count (default: 0) |
| `secrets` | integer | No | Secrets found (default: 0) |
| `difficulty` | string | No | Skill level name (default: "Unknown") |
| `completion_time` | integer | No | Seconds to complete level (default: 0) |
| `score` | integer | No | Pre-computed score (default: 0) |

**Score Formula:** The bootstrap JS computes the score client-side as:
```
score = kills * 100 + secrets * 500 - completion_time * 2
```
Minimum score is 0 (clamped).

**Response (201 -- Success):**
```json
{
  "result": {
    "sys_id": "abc123def456...",
    "success": true
  }
}
```

**Response (500 -- Failure):**
```json
{
  "result": {
    "success": false,
    "error": "Insert failed"
  }
}
```

**Example:**
```bash
curl -u admin:pass \
  -H "Content-Type: application/json" \
  -X POST https://<instance>/api/sndoom/sndoom_api/leaderboard \
  -d '{
    "player_name": "Doomguy",
    "level": "E1M1",
    "kills": 42,
    "secrets": 3,
    "difficulty": "Hurt Me Plenty",
    "completion_time": 180,
    "score": 5700
  }'
```

## Data Model

Scores are stored in the `u_x_sndoom_score` custom table, which extends ServiceNow's `task` base class.

| Column | SN Field | Type | Max Length | Index |
|--------|----------|------|-----------|-------|
| Player Name | `u_player_name` | String | 100 | -- |
| Level | `u_level` | String | 20 | -- |
| Kills | `u_kills` | Integer | -- | -- |
| Secrets | `u_secrets` | Integer | -- | -- |
| Difficulty | `u_difficulty` | String | 40 | -- |
| Completion Time | `u_completion_time` | Integer | -- | -- |
| Score | `u_score` | Integer | -- | -- |

Inherited from `task`: `sys_id`, `sys_created_on`, `sys_updated_on`, `sys_created_by`, `short_description`, and other standard fields.

The `short_description` is auto-populated on insert as: `SNDoom: <player_name> - <level>`.

## Server-Side Implementation

The API endpoints delegate to the `SNDoom_Leaderboard` Script Include:

```javascript
// GET /leaderboard handler
var lb = new SNDoom_Leaderboard();
var level = request.queryParams.level ? request.queryParams.level.toString() : "";
var limit = request.queryParams.limit ? request.queryParams.limit.toString() : "10";
var scores = lb.getTopScores(level, limit);
response.setBody({status: "ok", count: scores.length, scores: scores});

// POST /leaderboard handler
var lb = new SNDoom_Leaderboard();
var body = request.body.data;
var result = lb.submitScore({
  player_name: body.player_name,
  level: body.level,
  kills: body.kills,
  secrets: body.secrets,
  difficulty: body.difficulty,
  completion_time: body.completion_time,
  score: body.score
});
response.setStatus(result.success ? 201 : 500);
response.setBody(result);
```

## DOOM Difficulty Levels

The leaderboard accepts any string for `difficulty`, but the standard DOOM skill levels are:

| ID | Name |
|----|------|
| 1 | I'm Too Young to Die |
| 2 | Hey, Not Too Rough |
| 3 | Hurt Me Plenty |
| 4 | Ultra-Violence |
| 5 | Nightmare! |

## DOOM Episode 1 Levels

| ID | Name |
|----|------|
| E1M1 | Hangar |
| E1M2 | Nuclear Plant |
| E1M3 | Toxin Refinery |
| E1M4 | Command Control |
| E1M5 | Phobos Lab |
| E1M6 | Central Processing |
| E1M7 | Computer Station |
| E1M8 | Phobos Anomaly |
| E1M9 | Military Base (secret level) |
