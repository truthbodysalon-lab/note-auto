#!/bin/zsh
# コンサル記事を1日1本、有料(980円)で公開する（2026-12-27 masa指示）。launchd com.mt112.note-publish-consul
#  1) 公開する下書きを選ぶ（古い順・直近の公開と似たタイトルは飛ばして下書きのまま）
#  2) 本文にイメージ画像を2枚入れる（Codex。作れなければ画像なしで続ける）
#  3) 価格980円・メンバーシップ「有料記事読み放題プラン」・有料ラインはCodexが記事全体を読んで決める
export LANG=ja_JP.UTF-8 LC_ALL=ja_JP.UTF-8
export PATH=/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin:$PATH
NA=/Users/mt112/.note-auto
PROF=$NA/profiles/consul
LOG=/Users/mt112/note-cloud-kit/publish_consul.log
NOTIFY=/Users/mt112/.claude/scripts/notify.sh
echo "" >> $LOG
echo "=== $(date '+%F %T') コンサル・有料で1本公開 ===" >> $LOG

if ! /bin/zsh $NA/ensure_browser.sh "$LOG"; then
  echo "[FATAL] ブラウザ復旧不可のため中止" >> $LOG; echo "=== 完了 ===" >> $LOG; exit 0
fi
find $NA -name '.pub_done_consul_*' -mtime +7 -delete 2>/dev/null
FLAG=$NA/.pub_done_consul_$(date +%Y%m%d)
if [ -f "$FLAG" ]; then
  echo "[consul] 本日は公開済み。スキップ" >> $LOG; echo "=== 完了 ===" >> $LOG; exit 0
fi

SESS_OUT=$(/usr/bin/python3 $NA/session_alive.py consul 2>&1); SESS_RC=$?
if [ $SESS_RC -ne 0 ]; then
  echo "[consul] ⚠️セッション判定NG rc=$SESS_RC 詳細: ${SESS_OUT}" >> $LOG
  echo "=== 完了 ===" >> $LOG; exit 0   # ログイン切れの通知は post_local.sh が出す
fi

PICK=$(/usr/bin/python3 $NA/publish_paid.py $PROF consul --pick-only 2>&1); echo "$PICK" >> $LOG
KEY=$(echo "$PICK" | sed -n 's/^PICK //p')
if [ -z "$KEY" ]; then
  # 出せる下書きが無い日は1日1回だけ知らせる（今日すでに公開済みの日は知らせない）
  NF=$NA/.pub_none_consul_$(date +%Y%m%d)
  if echo "$PICK" | grep -q NO_TARGET && [ ! -f "$NF" ]; then
    printf 'ℹ️ noteコンサル記事: 今日は有料で出せる下書きがありませんでした。\n\n%s\n\n確認の取れていない数字や、別の人の名前が入った下書きは公開せずに残しています。' "$(echo "$PICK" | grep 本)" | $NOTIFY >> $LOG 2>&1
    touch "$NF"
  fi
  echo "[consul] 公開対象なし（待機）" >> $LOG; echo "=== 完了 ===" >> $LOG; exit 0
fi

/usr/bin/python3 $NA/body_images.py $PROF consul $KEY >> $LOG 2>&1 \
  || echo "[consul] 画像は入らなかった（画像なしで公開を続ける）" >> $LOG

OUT=$(/usr/bin/python3 $NA/publish_paid.py $PROF consul --key $KEY 2>&1); code=$?
echo "$OUT" >> $LOG
if [ $code -eq 0 ]; then
  touch "$FLAG"; echo "[consul] ✅本日1本 有料公開 完了" >> $LOG
else
  echo "[consul] ⚠️公開失敗→次回リトライ" >> $LOG
  # 同じ日に2回失敗したら1回だけ知らせる
  F2=$NA/.pub_fail_consul_$(date +%Y%m%d)
  if [ -f "$F2" ] && [ ! -f "$F2.notified" ]; then
    printf '⚠️ noteコンサル記事の有料公開が今日2回失敗しました。\n\n[詳細] %s\nログ: ~/note-cloud-kit/publish_consul.log' "$(echo "$OUT" | tail -2)" | $NOTIFY >> $LOG 2>&1
    touch "$F2.notified"
  fi
  touch "$F2"
fi
echo "=== 完了 ===" >> $LOG
