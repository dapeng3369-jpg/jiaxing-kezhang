#!/usr/bin/env bash
# 构建并发布到 GitHub Pages。用法: bash deploy.sh "本次改动说明"
set -euo pipefail
cd "$(dirname "$0")"
MSG="${1:-update site}"

python build.py

# 自动选代理：本机代理未开启时直连 github.com（已实测直连可用）
PX=""
for p in 7897 7890 10808 10809; do
  if timeout 2 bash -c "</dev/tcp/127.0.0.1/$p" >/dev/null 2>&1; then
    case "$p" in
      7897|10809) PX="socks5h://127.0.0.1:$p" ;;
      *)          PX="http://127.0.0.1:$p" ;;
    esac
    break
  fi
done

GIT="git -c http.https://github.com.proxy=${PX} -c https.https://github.com.proxy=${PX}"

# 历史对齐：只在不同提交历史但内容完全一致时才把本地对齐到远端（API 通道推送过会留下此状态）
if $GIT fetch origin main --quiet 2>/dev/null; then
  if ! git merge-base --is-ancestor origin/main HEAD 2>/dev/null; then
    if [ "$(git rev-parse origin/main^{tree})" = "$(git rev-parse HEAD^{tree})" ]; then
      git reset --hard origin/main >/dev/null && echo "history realigned to origin/main (content identical)"
    fi
  fi
fi

$GIT add -A
if $GIT diff --cached --quiet; then
  echo "no changes to publish"
  exit 0
fi
$GIT -c user.name="Hermes Bot" -c user.email="bot@local" commit -m "$MSG"
# 防止覆盖别的机器已推送的动态：本地落后于 origin/main 时先 rebase，冲突就停手
if $GIT fetch origin main --quiet 2>/dev/null && ! git merge-base --is-ancestor origin/main HEAD 2>/dev/null; then
  echo "origin/main ahead of local -> rebase before push"
  if ! $GIT -c user.name="Hermes Bot" -c user.email="bot@local" pull --rebase --autostash origin main; then
    git rebase --abort >/dev/null 2>&1
    echo "rebase conflict -> abort, not force-pushing (merge manually)" >&2
    exit 6
  fi
fi
if $GIT push origin main; then
  echo "pushed: $MSG"
else
  echo "git push failed (github.com unreachable) -> fallback to api.github.com"
  bash ./push_api.sh "$MSG"
fi
