# Make a companion

Open Settings → Companion, describe the character and click **Copy brief**. Send the brief to your agent. Import the returned JSON file or paste the JSON into the companion library. Preview it before saving. Use the menu beside a saved character to rename it, export a copy, replace its artwork or delete it.

[Luna](luna.json) is an example you can import or attach to the brief. Each pose is a 20 × 20 grid. A dot leaves the cell transparent. An asterisk follows the status color. Define up to 24 more colors with single uppercase letters or digits and six-digit RGB values.

Include at least one idle and one working pose. A second idle pose blinks. Up to four working frames play at six frames per second. Waiting, approval, completed, failed and ended each take a single optional pose. Approval falls back to waiting, then idle. Other missing states use idle. Reduce Motion keeps the first pose.

The app stores up to 24 custom characters locally. Each import is limited to 96 KiB. Sharing a brief and importing a file are separate actions. The app never sends your character idea to an agent.
