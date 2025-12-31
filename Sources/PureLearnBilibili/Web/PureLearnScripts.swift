import Foundation

enum PureLearnScripts {
  // 中文说明：
  // 1) 用 class 开关控制“净化模式”，避免重建 WebView。
  // 2) 只做隐藏/拦截，不做任何与播放链路相关的“破解/解析”。

  static let css: String = {
    // 尽量用范围选择器 + 兜底选择器，减少 B站改版导致全失效。
    // 注意：这些选择器不保证永远有效，我们保留“原始页面模式”开关兜底。
    return """
      body { overflow: hidden !important; }

      /* 覆盖 B站默认 min-width: 1080px，适配更窄窗口 */
      #app { min-width: 668px !important; }

      /* 顶部导航/侧边/推荐/评论/广告等（按需迭代） */
      .bili-header,
      #bili-header-container,
      #biliMainHeader,
      .right-container,
      .recommend-list,
      .recommend-list-v1,
      .rec-list,
      .reco-list,
      #comment,
      #commentapp,
      .comment-container,
      .reply-box,
      .bili-danmaku,
      #danmukuBox,
      .ad-report,
      #slide_ad,
      .video-card-ad-small,
      .pop-live-small-mode,
      .bpx-player-toast,
      .bpx-player-ad,
      .bpx-player-sending-bar,
      .video-info-meta,
      #v_desc,
      .video-tag-container,
      .up-panel-container,
      .fixed-sidenav-storage { display: none !important; }

      /* 说明：直接隐藏 #arc_toolbar_report 可能导致页面布局/交互异常，改为细粒度隐藏左右工具区 */
      .video-toolbar-left,
      .video-toolbar-right { display: none !important; }

      #arc_toolbar_report { border: none !important; }

      /* 主内容尽量铺满 */
      .video-container,
      .player-wrap,
      #playerWrap,
      .bpx-player-container { width: 100% !important; max-width: 100% !important; }

      """
  }()

  static let injectedJS: String = {
    // 约定：所有消息走一个 handler："purelearn"
    // message: { type: string, payload: any }
    return """
      (function() {
        if (window.__purelearn__) { return; }

        function post(type, payload) {
          try {
            window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.purelearn &&
              window.webkit.messageHandlers.purelearn.postMessage({ type: type, payload: payload });
          } catch (e) {
            // 静默：避免影响页面播放
          }
        }

              function ensureStyle() {
          var id = 'purelearn-style';
          var el = document.getElementById(id);
          if (!el) {
            el = document.createElement('style');
            el.id = id;
            el.type = 'text/css';
            el.appendChild(document.createTextNode("__PURELEARN_CSS__"));
                  (document.head || document.documentElement) && (document.head || document.documentElement).appendChild(el);
          }
        }

              // 播放方式：播完暂停（尽量阻止自动切集/连播）
              // 注意：B站内部实现可能变化，这里采用“尽早绑定 ended 捕获监听 + 立即 pause + 尝试阻断后续监听”的策略。
              var pauseOnEndEnabled = true;
              function setPauseOnEnd(enabled) {
                pauseOnEndEnabled = (enabled !== false);
                post('playMode', { mode: pauseOnEndEnabled ? 'pauseOnEnd' : 'default' });
              }

        function setCleanMode(enabled) {
          try {
            if (enabled) {
              ensureStyle();
              document.documentElement.classList.add('purelearn-clean');
            } else {
              document.documentElement.classList.remove('purelearn-clean');
            }
            post('cleanMode', { enabled: !!enabled });
          } catch (e) {
            post('error', { where: 'setCleanMode', message: String(e) });
          }
        }

        function extractPages() {
          try {
            var state = window.__INITIAL_STATE__;
            var videoData = state && state.videoData;
            var bvid = videoData && videoData.bvid;
            var title = (videoData && (videoData.title || videoData.episodeTitle)) || document.title || '';
            var pages = (videoData && videoData.pages) || [];
            var mapped = pages.map(function(p) {
              return { page: p.page, part: p.part || '' };
            });

            // 合集/系列（ugc_season）
            var season = videoData && videoData.ugc_season;
            var seasonTitle = (season && season.title) || '';
            var episodes = [];
            if (season && Array.isArray(season.sections)) {
              season.sections.forEach(function(sec) {
                var list = sec.episodes || sec.archives || [];
                if (!Array.isArray(list)) { list = []; }
                list.forEach(function(ep) {
                  var ebvid = ep.bvid || (ep.arc && ep.arc.bvid) || '';
                  var etitle = ep.title || (ep.arc && ep.arc.title) || '';
                  if (ebvid) {
                    episodes.push({ bvid: ebvid, title: etitle, section: sec.title || '' });
                  }
                });
              });
            }

            post('pages', { bvid: bvid || '', title: title, pages: mapped, seasonTitle: seasonTitle, episodes: episodes });
          } catch (e) {
            post('error', { where: 'extractPages', message: String(e) });
          }
        }

        function findVideo() {
          return document.querySelector('video');
        }

        var lastSentAt = 0;
        function reportProgress(force) {
          var v = findVideo();
          if (!v || !isFinite(v.currentTime) || !isFinite(v.duration)) return;

          var now = Date.now();
          if (!force && (now - lastSentAt) < 5000) return; // 5秒节流
          lastSentAt = now;

          // 获取当前页面的 bvid，用于 Swift 侧验证进度是否属于当前选中视频
          var state = window.__INITIAL_STATE__;
          var videoData = state && state.videoData;
          var bvid = (videoData && videoData.bvid) || '';

          post('progress', {
            bvid: bvid,
            currentTime: v.currentTime,
            duration: v.duration,
            ended: !!v.ended,
            paused: !!v.paused
          });
        }

        function wireProgress() {
          var v = findVideo();
          if (!v) return;
          // 避免重复绑定（B站会替换 DOM，我们会多次尝试 wire）
          if (v.__purelearnWired) return;
          v.__purelearnWired = true;

                // 关键：ended 捕获阶段监听，尽量先于播放器逻辑执行。
                // 如果 B站是通过 ended 事件触发“自动切集”，这里有机会拦住。
                if (!v.__purelearnPauseOnEndWired) {
                  v.__purelearnPauseOnEndWired = true;
                  v.addEventListener('ended', function(e) {
                    try {
                      if (!pauseOnEndEnabled) return;
                      // 先强制暂停（ended 后 currentTime 可能仍可读）
                      v.pause();
                      // 尝试阻断同目标后续监听
                      if (e && typeof e.stopImmediatePropagation === 'function') {
                        e.stopImmediatePropagation();
                      }
                      if (e && typeof e.stopPropagation === 'function') {
                        e.stopPropagation();
                      }
                    } catch (_) {
                      // 静默：不影响播放
                    }
                  }, true);
                }

          v.addEventListener('timeupdate', function() { reportProgress(false); }, { passive: true });
          v.addEventListener('pause', function() { reportProgress(true); }, { passive: true });
          v.addEventListener('ended', function() { reportProgress(true); }, { passive: true });
        }

        function wireReady() {
          // 页面可能会异步替换播放器：
          // 1) 初始快速轮询，尽快拿到 ready。
          // 2) 后续慢轮询，确保替换后仍能重新绑定进度。
          var tries = 0;
          var readySent = false;
          var lastVideo = null;

          var fastTimer = setInterval(function() {
            tries++;
            var v = findVideo();
            if (v && v !== lastVideo) {
              lastVideo = v;
              wireProgress();
            }

            if (!readySent && (v || tries >= 40)) {
              readySent = true;
              post('ready', { hasVideo: !!v });
            }

            if (tries >= 40) {
              clearInterval(fastTimer);
            }
          }, 500);

          // 慢轮询：防止 SPA 切换播放器后丢失监听
          setInterval(function() {
            var v2 = findVideo();
            if (v2 && v2 !== lastVideo) {
              lastVideo = v2;
              wireProgress();
            }
            // 兜底：定期触发一次节流上报（不强制）
            reportProgress(false);
          }, 10000);

          // 页面隐藏/退出时强制上报一次
          document.addEventListener('visibilitychange', function() {
            if (document.visibilityState === 'hidden') {
              reportProgress(true);
            }
          });
          window.addEventListener('pagehide', function() { reportProgress(true); });
        }

        // 对外暴露 API：Swift 侧通过 evaluateJavaScript 调用
        window.__purelearn__ = {
          setCleanMode: setCleanMode,
          extractPages: extractPages,
                reportProgress: function() { reportProgress(true); },
                setPauseOnEnd: setPauseOnEnd
        };

              // 默认：播完暂停
              setPauseOnEnd(true);

        wireReady();
        post('installed', { ok: true });
        post('ua', { ua: navigator.userAgent });
      })();
      """
  }()
}
