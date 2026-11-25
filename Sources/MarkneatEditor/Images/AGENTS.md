## Images

These instructions cover `Sources/MarkneatEditor/Images/`: loading, decoding, drawing, and resizing images in the rendered view.

- **Draw every image through `ImageCell`, an `NSObject` attachment cell.** Blocks render and measure off the main actor, where an `NSCell` subclass can't be made; `NSTextAttachment` overrides are never called on macOS.
- **Keep a cell's size a store lookup, never a value fixed at render.** A load lays mounted blocks out again in place (`Sources/MarkneatEditor/List/BlockListView+Images.swift`) without rendering anew; a fixed size would stay a placeholder's.
- **Give a block its image's size before it's measured whenever a file allows** (`ImageStore.naturalSize(of:key:)`). An image that grows as it loads on screen pushes everything below it, which the scroll benchmark counts as anchor jumps.
- **Load a web image only once its document is allowed them** (`BlockListView.allowsRemoteImages`): loading one tells its site the file was opened.
- **Resize only through `MarkdownDocument.resizeImage`** (`Sources/MarkneatKit/Editing/DocumentEdit+Images.swift`). A paragraph holding nothing but an `<img>` tag reads back as an HTML block, so writing one into a paragraph makes saving read the file again, which re-shows the document.
