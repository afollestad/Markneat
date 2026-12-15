/* Picks the page's platform before first paint: iOS for iPhones, iPads and
   other phones, the Mac for everyone else. It flags <html> with mode-mac or
   mode-ios, and with device-phone or device-ipad for which iOS captures lead.
   Runs after scripts/platform-gate.js, whose not-macos class it builds on. */
(function () {
    // The App Store listing, once there is one: the iOS button stays an inert
    // "Coming soon" until this is set.
    var APP_STORE_URL = '';

    var root = document.documentElement;
    var KEY = 'platform';

    function readStored() {
        try {
            return localStorage.getItem(KEY);
        } catch (e) {
            return null;
        }
    }

    function writeStored(mode) {
        try {
            localStorage.setItem(KEY, mode);
        } catch (e) {
            /* the choice holds until the page reloads */
        }
    }

    var ua = navigator.userAgent || '';
    var uaData = navigator.userAgentData;
    // iPadOS, and an iPhone asking for desktop sites, report a Mac; multi-touch
    // is what tells them apart from one.
    var touchMac = /Macintosh/.test(ua) && navigator.maxTouchPoints > 1;
    var phone = /iPhone|iPod/.test(ua) || (uaData ? uaData.mobile : /Mobi/.test(ua)) ||
        (touchMac && Math.min(screen.width, screen.height) < 600);
    var ios = root.classList.contains('not-macos') && (phone || touchMac || /iPad/.test(ua));

    function fromHash() {
        if (location.hash === '#ios') return 'ios';
        if (location.hash === '#mac') return 'mac';
        return null;
    }

    function apply(mode) {
        root.classList.toggle('mode-ios', mode === 'ios');
        root.classList.toggle('mode-mac', mode === 'mac');
    }

    // A link to #mac or #ios wins, as from the iOS app's own link to the Mac,
    // then the visitor's last choice; neither is saved from the address.
    var stored = readStored();
    apply(fromHash() || (stored === 'ios' || stored === 'mac' ? stored : ios ? 'ios' : 'mac'));
    root.classList.add(phone ? 'device-phone' : 'device-ipad');

    window.addEventListener('hashchange', function () {
        var mode = fromHash();
        if (mode) apply(mode);
    });

    document.addEventListener('DOMContentLoaded', function () {
        var links = document.querySelectorAll('[data-platform]');
        for (var i = 0; i < links.length; i++) {
            links[i].addEventListener('click', function (e) {
                var mode = this.getAttribute('data-platform');
                e.preventDefault();
                apply(mode);
                writeStored(mode);
                // A #mac or #ios left in the address would undo the choice on
                // a reload.
                if (fromHash()) history.replaceState(null, '', location.pathname + location.search);
                // This link just hid itself, so keyboard and screen reader
                // focus moves to the one that switches back.
                var back = document.querySelector('[data-platform="' + (mode === 'ios' ? 'mac' : 'ios') + '"]');
                if (back) back.focus();
            });
        }

        var store = document.getElementById('app-store-link');
        if (store && APP_STORE_URL) {
            store.href = APP_STORE_URL;
            store.removeAttribute('role');
            store.removeAttribute('aria-disabled');
        }
    });
})();
