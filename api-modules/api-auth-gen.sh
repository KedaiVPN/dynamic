#!/bin/bash
# Generate API Auth Key and send to Telegram
BIRed='\033[1;91m'
BIGreen='\033[1;92m'
BIYellow='\033[1;93m'
BICyan='\033[1;96m'
BIWhite='\033[1;97m'
UWhite='\033[4;37m'
NC='\033[0m'

clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                ${BIWhite}${UWhite}> GENERATE API AUTH KEY <${NC}                 ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo ""

if [[ ! -f /etc/nevermore-api/bot.conf ]]; then
    echo -e " ${BIRed}Error: Bot configuration not found. Please run 'Install Bot Tele' first.${NC}"
    read -n 1 -s -r -p " Press any key to continue"
    exit 1
fi

source /etc/nevermore-api/bot.conf

if [[ -z "$BOT_TOKEN" || -z "$CHAT_ID" ]]; then
    echo -e " ${BIRed}Error: Invalid bot configuration.${NC}"
    exit 1
fi

# Get Domain
domain=$(cat /etc/xray/domain 2>/dev/null)
if [[ -z "$domain" ]]; then
    domain=$(curl -s https://ipinfo.io/ip/)
fi

# Generate Key
key=$(openssl rand -hex 32)
echo "$key" > /etc/nevermore-api/auth.key
chmod 600 /etc/nevermore-api/auth.key

# Send to Telegram
msg="<b>New API Auth Key Generated</b>%0A%0A<b>Domain:</b> <code>$domain</code>%0A<b>Key:</b> <code>$key</code>%0A%0AUse this key to authenticate your API requests."
res=$(curl -s -X POST "https://api.telegram.org/bot$BOT_TOKEN/sendMessage" -d chat_id="$CHAT_ID" -d text="$msg" -d parse_mode="HTML")

echo ""
if [[ "$res" == *"\"ok\":true"* ]]; then
    echo -e " ${BIGreen}Success! Auth Key sent to your Telegram.${NC}"
else
    echo -e " ${BIRed}Failed to send message to Telegram.${NC}"
    echo -e " ${BIYellow}Response: ${BIWhite}$res${NC}"
fi
echo ""
read -n 1 -s -r -p " Press any key to continue"
