#!/bin/bash
# Telegram bildirimi kurulumu. Token SADECE sunucuya yazilir, bana veya kimseye gonderme.
echo "1) Telegram'da @BotFather'a /newbot yaz, ad ver, TOKEN'i al."
echo "2) Olusan botuna Telegram'dan 'merhaba' yaz (bu sart)."
read -s -p "TOKEN'i yapistir (ekranda gorunmez): " TOKEN; echo
R=$(curl -s "https://api.telegram.org/bot${TOKEN}/getUpdates")
CHAT=$(echo "$R" | python3 -c "import sys,json;d=json.load(sys.stdin);r=d.get('result',[]);print(r[-1]['message']['chat']['id'] if r else '')" 2>/dev/null)
if [ -z "$CHAT" ]; then echo "Chat bulunamadi. Botuna mesaj yazdin mi? Tekrar calistir."; exit 1; fi
printf "TOKEN=%s\nCHAT=%s\n" "$TOKEN" "$CHAT" > /root/telegram.env
chmod 600 /root/telegram.env
curl -s "https://api.telegram.org/bot${TOKEN}/sendMessage" --data-urlencode "chat_id=${CHAT}" --data-urlencode "text=✅ Kurulum tamam, bildirimler bu sohbete gelecek" >/dev/null
echo "Tamam. Telegram'a test mesaji gitti. Token /root/telegram.env icinde (sadece root okur)."
