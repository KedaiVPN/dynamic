#!/bin/bash
# Interactive script to setup Telegram Bot for API Auth
BIRed='\033[1;91m'
BIGreen='\033[1;92m'
BIYellow='\033[1;93m'
BICyan='\033[1;96m'
BIWhite='\033[1;97m'
UWhite='\033[4;37m'
NC='\033[0m'

clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║            ${BIWhite}${UWhite}> SETUP TELEGRAM BOT FOR API AUTH <${NC}           ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo ""
read -p " Enter Telegram Bot Token     : " token
read -p " Enter Telegram User/Chat ID  : " chatid

if [[ -z "$token" || -z "$chatid" ]]; then
    echo -e " ${BIRed}Error: Token and Chat ID are required.${NC}"
    exit 1
fi

mkdir -p /etc/nevermore-api
echo "BOT_TOKEN=$token" > /etc/nevermore-api/bot.conf
echo "CHAT_ID=$chatid" >> /etc/nevermore-api/bot.conf

echo ""
echo -e " ${BIGreen}Configuration saved to /etc/nevermore-api/bot.conf${NC}"
echo -e " ${BIYellow}You can now use 'Generate API Auth Key' from the menu.${NC}"
read -n 1 -s -r -p " Press any key to continue"
