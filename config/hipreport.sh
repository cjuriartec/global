#!/bin/sh
# ==============================================================================
# hipreport.sh  —  Informe HIP para OpenConnect (--csd-wrapper)
#
# Emite un informe HIP IDENTICO al que genera el GlobalProtect oficial de
# Windows (capturado de pan_gp_hrpt.xml del equipo 9CURIACH01). El MTC empezo
# a exigir una postura HIP que solo satisfacen Windows/macOS; el formato del
# template original de OpenConnect (anti-virus/anti-spyware, prodType 1/2, otro
# orden de atributos) NO emparejaba. Este reproduce el formato real:
#   - categoria unica "anti-malware"
#   - <Prod vendor="..." name="..." .../> auto-cerrado, prodType="3"
#   - interfaces, cifrado, firewall, patch-management y DLP reales
#
# Valores obtenidos con scripts/extract-hip-full.ps1. El informe HIP crudo de
# referencia (fuente de verdad versionada) esta en config/hip-report.captured.xml.
# Ultima recaptura: 2026-11-30 (pan_gp_hrpt.xml generado 11/30/2026 15:23:50).
#
# Campos dinamicos (los exige OpenConnect/servidor): md5, user-name, ip, hora.
# Identidad y postura: valores reales del equipo (impersonado).
# ==============================================================================

# ---- Argumentos que pasa OpenConnect ----
COOKIE=
IP=
IPV6=
MD5=
CLIENTOS=Windows

while [ "$1" ]; do
    if [ "$1" = "--cookie" ];      then shift; COOKIE="$1"; fi
    if [ "$1" = "--client-ip" ];   then shift; IP="$1"; fi
    if [ "$1" = "--client-ipv6" ]; then shift; IPV6="$1"; fi
    if [ "$1" = "--md5" ];         then shift; MD5="$1"; fi
    if [ "$1" = "--client-os" ];   then shift; CLIENTOS="$1"; fi
    shift
done

if [ -z "$COOKIE" ] || [ -z "$MD5" ] || [ -z "$IP$IPV6" ]; then
    echo "Parameters --cookie, --md5, and --client-ip and/or --client-ipv6 are required" >&2
    exit 1
fi

# Usuario desde la cookie (para que el user-name del HIP cuadre con la sesion)
USER=$(echo "$COOKIE" | sed -rn 's/(.+&|^)user=([^&]+)(&.+|$)/\2/p')
[ -z "$USER" ] && USER="curiarte-ext%40on.pe"

# Identidad real del equipo impersonado (overridable por entorno)
HOSTID="${HIP_HOSTID:-d1d256a5-868e-487e-b4e7-388c9b5bbc15}"
HOSTNAME_REAL="${HIP_HOSTNAME:-9CURIACH01}"
DOMAIN_REAL="${HIP_DOMAIN:-optical-ip.com}"

# Hora y fecha (la firma del antivirus se mantiene "al dia")
NOW=$(date +'%m/%d/%Y %H:%M:%S')
SIGDATE=$(date +'%Y.%m.%d')
DAY=$(date +'%d')
MONTH=$(date +'%m')
YEAR=$(date +'%Y')

cat <<EOF
<hip-report>
	<md5-sum>$MD5</md5-sum>
	<user-name>$USER</user-name>
	<domain></domain>
	<host-name>$HOSTNAME_REAL</host-name>
	<host-id>$HOSTID</host-id>
	<ip-address>$IP</ip-address>
	<ipv6-address>$IPV6</ipv6-address>
	<generate-time>$NOW</generate-time>
	<hip-report-version>4</hip-report-version>
	<categories>
		<entry name="host-info">
			<client-version>6.2.8-263</client-version>
			<os>Microsoft Windows 11 Pro , 64-bit</os>
			<os-vendor>Microsoft</os-vendor>
			<domain>$DOMAIN_REAL</domain>
			<host-name>$HOSTNAME_REAL</host-name>
			<host-id>$HOSTID</host-id>
			<network-interface>
				<entry name="{CF2AD841-014E-4176-BD1C-FB2E170AF2B2}">
					<description>PANGP Virtual Ethernet Adapter Secure #2</description>
					<mac-address>02-50-41-00-00-01</mac-address>
					<ip-address>
						<entry name="$IP"/>
					</ip-address>
				</entry>
				<entry name="{22994C66-302A-470E-8C33-9A2A3EDB6570}">
					<description>Realtek 8852BE-VT Wireless LAN WiFi 6 PCI-E NIC</description>
					<mac-address>8C-8B-5B-06-10-4D</mac-address>
					<ip-address>
						<entry name="10.23.62.115"/>
					</ip-address>
					<ipv6-address>
						<entry name="fe80::1220:425a:282a:4e5f"/>
					</ipv6-address>
				</entry>
				<entry name="{43511DFC-DA8A-4B78-9698-955ED20084C7}">
					<description>Hyper-V Virtual Ethernet Adapter</description>
					<mac-address>00-15-5D-86-01-00</mac-address>
					<ip-address>
						<entry name="172.21.16.1"/>
					</ip-address>
				</entry>
				<entry name="{E7577B33-C0D4-11F0-90BF-806E6F6E6963}">
					<description>Software Loopback Interface 1</description>
					<mac-address></mac-address>
					<ip-address>
						<entry name="127.0.0.1"/>
					</ip-address>
				</entry>
			</network-interface>
		</entry>
		<entry name="anti-malware">
			<list>
				<entry>
					<ProductInfo>
						<Prod vendor="Sophos Limited" name="Sophos Endpoint Agent" version="2026.2.2.1.0" defver="$SIGDATE" engver="3.98.2.1" datemon="$MONTH" dateday="$DAY" dateyear="$YEAR" prodType="3" osType="1"/>
						<real-time-protection>yes</real-time-protection>
						<last-full-scan-time>n/a</last-full-scan-time>
					</ProductInfo>
				</entry>
				<entry>
					<ProductInfo>
						<Prod vendor="Microsoft Corporation" name="Windows Defender" version="4.18.25100.9008" defver="1.441.326.0" engver="1.1.25100.9002" datemon="11" dateday="18" dateyear="2025" prodType="3" osType="1"/>
						<real-time-protection>n/a</real-time-protection>
						<last-full-scan-time>n/a</last-full-scan-time>
					</ProductInfo>
				</entry>
			</list>
		</entry>
		<entry name="disk-backup">
			<list>
				<entry>
					<ProductInfo>
						<Prod vendor="Microsoft Corporation" name="Microsoft OneDrive" version="26.212.1029.0006"/>
						<last-backup-time>n/a</last-backup-time>
					</ProductInfo>
				</entry>
				<entry>
					<ProductInfo>
						<Prod vendor="Microsoft Corporation" name="Windows File History" version="10.0.26100.9949"/>
						<last-backup-time>n/a</last-backup-time>
					</ProductInfo>
				</entry>
				<entry>
					<ProductInfo>
						<Prod vendor="Microsoft Corporation" name="Windows Backup and Restore" version="10.0.26100.9949"/>
						<last-backup-time>n/a</last-backup-time>
					</ProductInfo>
				</entry>
			</list>
		</entry>
		<entry name="disk-encryption">
			<list>
				<entry>
					<ProductInfo>
						<Prod vendor="Sophos Limited" name="Sophos Endpoint Agent" version="2026.2.2.1.0"/>
						<drives>
							<entry>
								<drive-name>All</drive-name>
								<enc-state>unknown</enc-state>
							</entry>
						</drives>
					</ProductInfo>
				</entry>
				<entry>
					<ProductInfo>
						<Prod vendor="Microsoft Corporation" name="BitLocker Drive Encryption" version="10.0.26100.9549"/>
						<drives>
							<entry>
								<drive-name>C:\\</drive-name>
								<enc-state>encrypted</enc-state>
							</entry>
							<entry>
								<drive-name>All</drive-name>
								<enc-state>encrypted</enc-state>
							</entry>
						</drives>
					</ProductInfo>
				</entry>
			</list>
		</entry>
		<entry name="firewall">
			<list>
				<entry>
					<ProductInfo>
						<Prod vendor="Sophos Limited" name="Sophos Endpoint Agent" version="2026.2.2.1.0"/>
						<is-enabled>yes</is-enabled>
					</ProductInfo>
				</entry>
				<entry>
					<ProductInfo>
						<Prod vendor="Microsoft Corporation" name="Windows Firewall" version="10.0.26100.9711"/>
						<is-enabled>yes</is-enabled>
					</ProductInfo>
				</entry>
			</list>
		</entry>
		<entry name="patch-management">
			<list>
				<entry>
					<ProductInfo>
						<Prod vendor="Trellix" name="Trellix Agent" version="5.8.7.752"/>
						<is-enabled>yes</is-enabled>
					</ProductInfo>
				</entry>
				<entry>
					<ProductInfo>
						<Prod vendor="Microsoft Corporation" name="Windows Update Agent" version="1510.2610.1012.0"/>
						<is-enabled>yes</is-enabled>
					</ProductInfo>
				</entry>
				<entry>
					<ProductInfo>
						<Prod vendor="ZOHO Corp" name="ManageEngine Endpoint Central - Agent" version="11.4.2540.11.W"/>
						<is-enabled>yes</is-enabled>
					</ProductInfo>
				</entry>
			</list>
			<missing-patches/>
		</entry>
		<entry name="data-loss-prevention">
			<list>
				<entry>
					<ProductInfo>
						<Prod vendor="Trellix" name="Trellix Data Loss Prevention - Endpoint" version="11.14.0.4142"/>
						<is-enabled>yes</is-enabled>
					</ProductInfo>
				</entry>
			</list>
		</entry>
	</categories>
</hip-report>
EOF
