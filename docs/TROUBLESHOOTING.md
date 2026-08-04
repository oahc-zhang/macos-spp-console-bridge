# Troubleshooting

## SecureCRT says connected but no console output appears

`Connected` in a Raw Session only confirms the local TCP connection. Check that the App also shows `Bluetooth: connected`.

If Bluetooth is disconnected, input is intentionally dropped rather than buffered. Wait for reconnection and press Enter again.

## The paired adapter is not listed

1. Pair it in macOS System Settings.
2. Return to the App and click `Refresh devices`.
3. If it was removed with “Forget This Device”, pair it again using the vendor PIN.

## RFCOMM times out repeatedly

- Confirm the adapter is powered on and not connected to another host.
- Confirm the RFCOMM channel. Channel `1` is common but not guaranteed.
- Stop any application using the generated `/dev/cu.*` port.
- Turn the adapter off for five seconds, turn it on, and wait through one 15-second retry cycle.

## TCP listener cannot start

Another process is probably using the configured port. Select another port above 1024, or stop the process that owns the port.

## Terminal control keys

SecureCRT Raw Sessions preserve normal terminal behavior including Tab, arrow keys, and control characters. A basic `nc` client may require additional terminal-mode configuration.

## Unsupported operations

The bridge carries data bytes only. Serial BREAK, DTR, RTS, and hardware flow-control operations are not transported over the local TCP connection.
