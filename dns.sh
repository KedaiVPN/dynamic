#!/bin/bash
# =========================================
# Quick Setup | Script Setup Manager
# Edition : Stable Edition V1.0
# Auther  : Kedai SSH
# (C) Copyright 2022
# =========================================
P='\e[0;35m'
B='\033[0;36m'
G='\033[0;32m'
NC='\e[0m'
N='\e[0m'
BIRed='\033[1;91m'
BIGreen='\033[1;92m'
BIYellow='\033[1;93m'
BICyan='\033[1;96m'
BIWhite='\033[1;97m'
UWhite='\033[4;37m'
clear && printf '\033[3J'
echo -e "${BIRed} ╔══════════════════════════════════════════════════════════╗${NC}"
echo -e "${BIRed} ║                    ${BIWhite}${UWhite}> DNS CHANGER MENU <${NC}                  ${BIRed}║${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
dnsfile="/root/dns"
if test -f "$dnsfile"; then
udns=$(cat /root/dns)
echo -e " ${BIYellow}Active DNS : ${BICyan}$udns${NC}"
echo -e "${BIRed} ╠══════════════════════════════════════════════════════════╣${NC}"
fi
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}01${BIRed}]${BIWhite} Temporary DNS                                     ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}02${BIRed}]${BIWhite} Permanent DNS                                     ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}03${BIRed}]${BIWhite} Reset DNS To Default                              ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite}04${BIRed}]${BIWhite} Update resolv.conf Latest                         ${BIRed}║${NC}"
echo -e "${BIRed} ║   ${BIRed}[${BIWhite} x${BIRed}]${BIWhite} Back To Main Menu                                 ${BIRed}║${NC}"
echo -e "${BIRed} ╚══════════════════════════════════════════════════════════╝${NC}"
echo -e "     ${BIYellow}Press x or [ Ctrl+C ] • To-${BIWhite}Exit${NC}"
echo ""
read -p " Select From Options [1-4 or x] : " dns
echo -e ""
case $dns in
1|01)
clear && printf '\033[3J'
echo -e "\033[1;37mTemporary DNS - Back To Default DNS After Rebooting VPS\033[0m"
echo ""
read -p "Please Insert DNS : " dns1
if [ -z $dns1 ]; then
echo ""
echo "Please Insert DNS !"
sleep 1
clear && printf '\033[3J'
dns
fi
rm /etc/resolv.conf
touch /etc/resolv.conf
echo "$dns1" > /root/dns
echo "nameserver $dns1" >> /etc/resolv.conf
systemctl restart resolvconf.service
echo ""
echo -e "\e[032;1mDNS $dns1 sucessfully insert in VPS\e[0m"
echo ""
cat /etc/resolv.conf
sleep 1
clear && printf '\033[3J'
dns
;;
2|02)
clear && printf '\033[3J'
echo ""
read -p " Please Insert DNS : " dns2
if [ -z $dns2 ]; then
echo ""
echo -e " ${BIRed}Please Insert DNS !${NC}"
sleep 1
clear && printf '\033[3J'
dns
fi
rm /etc/resolv.conf
rm /etc/resolvconf/resolv.conf.d/head
touch /etc/resolv.conf
touch /etc/resolvconf/resolv.conf.d/head
echo "$dns2" > /root/dns
echo "nameserver $dns2" >> /etc/resolv.conf
echo "nameserver $dns2" >> /etc/resolvconf/resolv.conf.d/head
systemctl restart resolvconf.service
echo ""
echo -e " ${BIGreen}DNS $dns2 sucessfully insert in VPS${NC}"
echo ""
cat /etc/resolvconf/resolv.conf.d/head
sleep 1
clear && printf '\033[3J'
dns
;;
3|03)
clear && printf '\033[3J'
echo ""
read -p " Reset To Default DNS [Y/N] : " -e answer
if [ "$answer" = 'y' ] || [ "$answer" = 'Y' ]; then
rm /root/dns
echo ""
echo -e " [ ${BIGreen}INFO${NC} ] Delete Resolv.conf DNS"
echo "nameserver 8.8.8.8" > /etc/resolv.conf
sleep 1
echo -e " [ ${BIGreen}INFO${NC} ] Delete Resolv.conf.d/head DNS"
echo "nameserver 8.8.8.8" > /etc/resolvconf/resolv.conf.d/head
sleep 1
else if [ "$answer" = 'n' ] || [ "$answer" = 'N' ]; then
echo -e ""
echo -e " [ ${BIYellow}INFO${NC} ] Operation Cancelled By User"
sleep 1
fi
fi
clear && printf '\033[3J'
dns
;;
4|04)
clear && printf '\033[3J'
apt install resolvconf
;;
5|05|x|X)
clear && printf '\033[3J'
menu
;;
*)
echo "Please enter an correct number"
clear && printf '\033[3J'
dns
;;
esac
