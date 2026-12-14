# Expire unaccepted capture requests on disconnect

If the watch loses its connection before the phone accepts a capture request, that request expires. The apps reconnect automatically when the link is available again, and a fresh shutter press is required to take a new photograph.

The phone accepts one capture at a time and finishes an accepted capture if Bluetooth drops while the companion app stays open, including any countdown already in progress. On reconnect, the watch asks for the outcome of that capture request and shows **Saved**, **Failed**, or **Check phone**. **Saved** means the phone confirmed that the photograph is in its gallery.
