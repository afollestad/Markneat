/* The hero's comparisons of the Markdown source and the rendered view, one
   per device. This runs synchronously in <head> so the two captures share one
   box on the first frame instead of stacking first and collapsing;
   styles/index-common.css lays the stacked version out when this never
   runs. */
(function () {
    // Drives the overlaid layout in styles/index-common.css.
    document.documentElement.classList.add('has-compare');

    document.addEventListener('DOMContentLoaded', function () {
        var stages = document.querySelectorAll('.compare');
        for (var i = 0; i < stages.length; i++) {
            var range = stages[i].querySelector('.compare-range');
            if (range) attach(stages[i], range);
        }
    });

    function attach(stage, range) {
        var min = Number(range.min);
        var max = Number(range.max);

        // The range input holds the position: arrow keys and assistive
        // technology change it natively, and pointers write to it below.
        function render() {
            var value = Number(range.value);
            stage.style.setProperty('--split', value + '%');
            range.setAttribute('aria-valuetext',
                value + '% Markdown source, ' + (100 - value) + '% rendered');
        }

        function moveTo(clientX) {
            var rect = stage.getBoundingClientRect();
            if (!rect.width) return;
            var value = Math.round((clientX - rect.left) / rect.width * 100);
            range.value = String(Math.min(max, Math.max(min, value)));
            render();
        }

        range.addEventListener('input', render);

        // Pointers drag anywhere on the window rather than on the input: iOS
        // only moves a range's thumb from the thumb itself, and a thumb's
        // width skews where a click on the track lands.
        var drag = null;
        // How far a touch travels sideways before it counts as a drag.
        var slop = 6;

        stage.addEventListener('pointerdown', function (e) {
            if (e.button !== 0) return;
            // A mouse or pen press is a grab, so the divider jumps to it. A
            // touch may be the start of a page scroll over the window, which
            // fills a phone's width, so it takes the divider only once it
            // moves sideways.
            drag = {
                id: e.pointerId,
                x: e.clientX,
                y: e.clientY,
                engaged: e.pointerType !== 'touch'
            };
            if (drag.engaged) moveTo(e.clientX);
            // So the drag keeps going when the pointer leaves the window.
            stage.setPointerCapture(e.pointerId);
        });

        stage.addEventListener('pointermove', function (e) {
            if (!drag || e.pointerId !== drag.id) return;
            if (!drag.engaged) {
                var dx = Math.abs(e.clientX - drag.x);
                var dy = Math.abs(e.clientY - drag.y);
                if (dx < slop || dx <= dy) return;
                drag.engaged = true;
            }
            moveTo(e.clientX);
        });

        stage.addEventListener('pointerup', function (e) {
            if (!drag || e.pointerId !== drag.id) return;
            // A touch that ends without having dragged or scrolled is a tap.
            if (!drag.engaged) moveTo(e.clientX);
            drag = null;
        });

        // pointercancel is how a touch that turns into a page scroll ends:
        // touch-action leaves upward and downward pans to the browser. Losing
        // the capture covers a release the page never hears about, which
        // would otherwise leave the divider following a bare hover.
        function end(e) {
            if (drag && e.pointerId === drag.id) drag = null;
        }

        stage.addEventListener('pointercancel', end);
        stage.addEventListener('lostpointercapture', end);

        render();
    }
})();
