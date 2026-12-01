FClobby installation
====================

Requirements
------------
- Forged Alliance Forever installed through the FAF client.
- The downloaded FClobby.zip release. No compiler or Go installation is needed.

Install
-------
1. Close the FAF client and Forged Alliance completely.

2. Extract FClobby.zip. It contains:

     init_fclobby.lua
     FClobby\
       FClobby.exe
       README.txt
       hook\
       games\

3. Copy init_fclobby.lua into:

     C:\ProgramData\FAForever\bin\

4. Copy the complete FClobby folder into:

     C:\ProgramData\FAForever\

   The resulting paths must include:

     C:\ProgramData\FAForever\bin\init_fclobby.lua
     C:\ProgramData\FAForever\FClobby\FClobby.exe
     C:\ProgramData\FAForever\FClobby\hook\
     C:\ProgramData\FAForever\FClobby\games\

5. Right-click C:\ProgramData\FAForever\FClobby\FClobby.exe, select
   Properties, and enable Unblock if Windows displays that option.

6. Configure the FAF client to launch through FClobby.exe.

   Rust FAF client:

   a. Close the FAF client completely, including its tray icon.
   b. Open this file in a text editor:

        %APPDATA%\FAForever\FAForever Client\config\settings.json

   c. Find launchWrapper inside the game section and set it to:

        "launchWrapper": "C:\\ProgramData\\FAForever\\FClobby\\FClobby.exe"

      If launchWrapper is absent, add it inside the "game" object.
   d. Save the file and restart the FAF client.

   Java FAF client:

   a. Open Settings > Forged Alliance.
   b. Set the executable decorator to:

        "C:\ProgramData\FAForever\FClobby\FClobby.exe" %s

7. Host or join a custom game. Search the game log for "FCLobby" to verify
   that the lobby loaded.

Update
------
1. Close the FAF client and Forged Alliance completely.
2. Extract the new FClobby.zip.
3. Replace C:\ProgramData\FAForever\bin\init_fclobby.lua.
4. Replace the existing C:\ProgramData\FAForever\FClobby folder with the
   folder from the new release.

Disable or uninstall
--------------------
1. Clear launchWrapper in the Rust client settings, or restore the Java
   executable decorator to %s.
2. The client will launch normal FAF again.
3. After closing FAF, the following installed files may be deleted:

     C:\ProgramData\FAForever\bin\init_fclobby.lua
     C:\ProgramData\FAForever\bin\init_fclobby_launch.lua
     C:\ProgramData\FAForever\FClobby\

Troubleshooting
---------------
If FClobby does not load, provide both:

  C:\ProgramData\FAForever\FClobby\FClobby.log
  The game log from the failed launch
