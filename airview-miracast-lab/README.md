# AirView Miracast Probe 01

Diagnostic executable for jailbroken iPad1,1 / iOS 5.1.1. Isolated from
both AirViewAndroid.app and the existing AirViewReceiver.app (RX66).

- Normal invocation enumerates local interfaces and checks dynamically
  exported symbols. It does not invoke private Wi-Fi functions or change
  Wi-Fi settings; symbols are exploratory, not a capability guarantee.
- Optional `--advertise` publishes an experimental standard DNS-SD
  _display._tcp service on en0 with TCP 7250 for 90 seconds, only if the
  iPad has an RFC1918 IPv4 address. Use a trusted private network.
  This checks LAN discovery only; P2P discovery, WFD negotiation,
  HDCP and A/V streaming are not implemented. Incoming TCP sockets
  are closed without establishing a session.
- A missing device on the Xiaomi is expected if native casting requires
  P2P WFD discovery. DNS-SD registration alone is not a Miracast receiver.

Copy the tar.gz to /var/mobile on the iPad and extract into its own folder:

    mkdir -p /var/mobile/airview-miracast-probe
    tar -xzmf /var/mobile/AirView-Miracast-Probe-01.tar.gz -C /var/mobile/airview-miracast-probe
    chmod 755 /var/mobile/airview-miracast-probe/AirView-Miracast-Probe
    /var/mobile/airview-miracast-probe/AirView-Miracast-Probe

For the optional direct LAN discovery test, run:

    /var/mobile/airview-miracast-probe/AirView-Miracast-Probe --advertise

Then open the Xiaomi system Cast screen and look for AirView Miracast Probe.
Send the terminal output and whether the name appeared. No SpringBoard
restart or system installation is required.
