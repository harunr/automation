# Long story video, start to finish
Use when: video script, episode, story video, long video, mystery 99, arabian nights, vikram, betal, next episode, series
About: one 6 to 10 minute story episode as a video_script draft, from channel check to metadata.
Default: yes

1. Channel first. Read config\video-series.json: pick the channel the task names (else the first "live" channel in
   "channels"), then its series in that channel's "order" (round robin). Never put one channel's series on another.
   Read the channel's "style" and state\memory\video-<channel>.md (what worked, what to avoid) if it exists.
2. Episode. List the last 30 days of video_script drafts for that series; the new one is the next episode number.
   Never repeat a tale. Public-domain tales are retold in your own words; facts need a named public source.
3. Promise. One sentence: what the viewer gets by the end ("how a merchant talks his way out of death"). Every scene
   must serve it.
4. Cold open (first 10 seconds, word for word): start inside the most tense moment, then the question the video
   answers. No greeting, no channel intro, no "in this video".
5. Scenes: 8 to 14, 30 to 60 seconds each. Each scene ends with an open loop (a question, a threat, a choice) so the
   next scene is earned. Put a turn or reveal around 30%, 60% and 85% of the runtime: that is where viewers leave.
6. Each scene object: narration (exact voiceover words, short spoken sentences), visual (subject, setting, light,
   mood, "cinematic, 16:9", no text, no logos, no real faces), camera (shot and move), sound (music mood, effects),
   seconds. Visuals change at least every 8 to 12 seconds.
7. Ending: pay off the promise, one question to the viewer for comments, a one-line tease of the next episode.
8. Voiceover: the whole narration as one text with <break time="1.0s" /> between scenes. No stage directions.
9. Metadata: run the title-description playbook. Thumbnail: one image, placement thumbnail, 16:9, 2 to 4 big words
   in thumbnail_text that add to the title instead of repeating it.
10. Before you save: runtime adds up to 6 to 10 minutes; channel_id, series and episode are set; no modern
    film, book or game characters; "why" names the source tale or the facts' sources.
