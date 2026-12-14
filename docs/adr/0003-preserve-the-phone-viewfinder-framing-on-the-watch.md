# Preserve the phone viewfinder framing on the watch

The released watch preview must show the full image visible in the phone viewfinder, including the edges. This makes the watch useful for checking the composition after stepping away from the phone, even when the image needs to be scaled down to fit the round display. An early feasibility test can use a crop from the center of the image.

Both views show the area that will appear in the saved photograph, including when a resolution change changes its aspect ratio. If the watch view stops updating, it keeps the last complete frame marked **Stale**. The shutter stays available while the camera is ready.
