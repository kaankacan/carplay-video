// Both documents play the bundled H.264/AAC clip from an actual tap. This
// verifies frames with sound enabled, not the volume of the physical speakers.
(() => {
  const page = document.title;
  const video = document.querySelector('video');
  document.querySelector('button').addEventListener('click', async event => {
    if (!event.isTrusted) return;
    try {
      await video.play();
      const start = video.currentTime;
      let first, last = -1, frames = 0;
      const frame = (_, info) => {
        if (!video.paused && !video.muted && video.volume > 0 && !video.error &&
            info.width > 0 && info.height > 0 && info.mediaTime > last) {
          if (first === undefined) first = info.mediaTime;
          last = info.mediaTime;
          if (++frames >= 3 && last - first > 1 && video.currentTime - start > 1) {
            document.title = page + ' oynuyor';
            return;
          }
        }
        video.requestVideoFrameCallback(frame);
      };
      video.requestVideoFrameCallback(frame);
    } catch (error) {
      document.title = page + ' ' + error.name;
    }
  }, {once: true});
  document.title = page + ' hazır';
})();
