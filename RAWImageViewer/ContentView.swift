import SwiftUI
import UniformTypeIdentifiers
import AppKit

struct ContentView: View {
    @State private var isInspectorVisible = false
    @State private var isImporterPresented = false
    @State private var files: [URL] = []
    @State private var selectedFile: URL? = nil
    @State private var selectedFolderURL: URL? = nil
    @State private var hasActiveFolderScope: Bool = false
    
    var body: some View {
        NavigationSplitView {
            SidebarView(files: $files, selectedFile: $selectedFile)
        } detail: {
            ImageViewerView(selectedFile: selectedFile)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: { isInspectorVisible.toggle() }) {
                            Label("Info", systemImage: "info.circle")
                                .help("Show or hide metadata/info panel")
                        }
                    }
                    ToolbarItem(placement: .automatic) {
                        Button(action: { isImporterPresented = true }) {
                            Label("Open", systemImage: "folder")
                                .help("Open a folder to browse images and RAW files")
                        }
                    }
                }
                .inspector(isPresented: $isInspectorVisible) {
                    MetadataInspectorView(selectedFile: selectedFile)
                }
                .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                    switch result {
                    case .success(let urls):
                        guard let folderURL = urls.first else { return }
                        print("Selected folder: \(folderURL.path)")

                        // Stop previous folder scope if any
                        if hasActiveFolderScope, let old = selectedFolderURL {
                            old.stopAccessingSecurityScopedResource()
                            hasActiveFolderScope = false
                        }

                        guard folderURL.startAccessingSecurityScopedResource() else {
                            print("Failed to start accessing security-scoped resource for: \(folderURL.path)")
                            return
                        }
                        selectedFolderURL = folderURL
                        hasActiveFolderScope = true

                        do {
                            let resourceKeys: [URLResourceKey] = [.isDirectoryKey]
                            let fileManager = FileManager.default
                            let directoryEnumerator = fileManager.enumerator(at: folderURL, includingPropertiesForKeys: resourceKeys)
                            if directoryEnumerator == nil {
                                print("directoryEnumerator is nil for: \(folderURL.path)")
                            }
                            var foundFiles: [URL] = []
                            while let file = directoryEnumerator?.nextObject() as? URL {
                                do {
                                    let resourceValues = try file.resourceValues(forKeys: Set(resourceKeys))
                                    if resourceValues.isDirectory == false {
                                        let ext = file.pathExtension.lowercased()
                                        print("Found file: \(file.path) (ext: \(ext))")
                                        if ["nef", "cr2", "arw", "dng", "rw2", "raf", "orf", "pef", "jpg", "jpeg", "png", "heic", "tif", "tiff", "bmp", "gif"].contains(ext) {
                                            foundFiles.append(file)
                                            print("Added: \(file.lastPathComponent)")
                                        }
                                    }
                                } catch {
                                    print("Failed to get resource values for: \(file.path) -- Error: \(error)")
                                }
                            }
                            files = foundFiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                            print("Total added files: \(files.count)")
                            if !files.contains(where: { $0 == selectedFile }) {
                                selectedFile = files.first
                            }
                        } catch {
                            // Handle error if needed
                        }
                    case .failure:
                        break
                    }
                }
        }
        .onDisappear {
            if hasActiveFolderScope, let folder = selectedFolderURL {
                folder.stopAccessingSecurityScopedResource()
                hasActiveFolderScope = false
            }
        }
    }
}

struct SidebarView: View {
    @Binding var files: [URL]
    @Binding var selectedFile: URL?
    
    var body: some View {
        List(selection: $selectedFile) {
            ForEach(files, id: \.self) { file in
                Text(file.lastPathComponent)
                    .tag(file)
            }
        }
        .navigationTitle("Files")
    }
}

struct ImageViewerView: View {
    var selectedFile: URL?
    @State private var nsImage: NSImage? = nil
    @State private var loadError: String? = nil
    @State private var currentURL: URL? = nil

    var body: some View {
        Group {
            if let image = nsImage {
                ZoomableImageView(image: image)
                    .background(Color(nsColor: .windowBackgroundColor))
            } else if let url = selectedFile {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading \(url.lastPathComponent)")
                        .foregroundStyle(.secondary)
                    if let loadError {
                        Text(loadError)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("Select a file to view")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: selectedFile) {
            await loadSelected()
        }
    }

    @MainActor
    private func loadSelected() async {
        nsImage = nil
        loadError = nil
        currentURL = selectedFile
        guard let url = selectedFile else { return }

        do {
            if let image = try await loadPreviewImage(for: url, maxDimension: 3000) {
                // Ensure still the same selection
                if currentURL == url {
                    nsImage = image
                }
            } else {
                loadError = "Unsupported or unreadable image."
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func loadPreviewImage(for url: URL, maxDimension: Int) async throws -> NSImage? {
        // Use ImageIO to generate a thumbnail/preview that works for RAW and standard formats
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxDimension, 512)
        ]

        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }

        // Try embedded preview first (often for RAW)
        if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) ?? CGImageSourceCreateImageAtIndex(src, 0, options as CFDictionary) {
            return NSImage(cgImage: cg, size: .zero)
        }
        return nil
    }
}

private struct ZoomableImageView: View {
    let image: NSImage
    @State private var zoom: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastDrag: CGSize = .zero
    @State private var didSetInitialFit: Bool = false
    @State private var userAdjustedZoom: Bool = false

    private let contentInset: CGFloat = 16

    private func computeFitZoom(container: CGSize, imageSize: CGSize) -> CGFloat {
        guard imageSize.width > 0 && imageSize.height > 0 && container.width > 0 && container.height > 0 else { return 1.0 }
        let scaleW = container.width / imageSize.width
        let scaleH = container.height / imageSize.height
        // Leave a small margin so scrollbars don't appear unnecessarily
        let fit = min(scaleW, scaleH) * 0.98
        return min(8.0, max(0.1, fit))
    }
    
    var body: some View {
        GeometryReader { geo in
            let fitZoom = computeFitZoom(container: geo.size, imageSize: image.size)
            ScrollView([.horizontal, .vertical]) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(
                        width: max(geo.size.width - (contentInset * 2), image.size.width * zoom),
                        height: max(geo.size.height - (contentInset * 2), image.size.height * zoom)
                    )
                    .padding(contentInset)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                    .gesture(magnificationGesture)
                    .gesture(dragGesture)
                    .animation(.snappy(duration: 0.12), value: zoom)
                    .onChange(of: image.size) { _ in
                        // Reset fit when a new image arrives
                        didSetInitialFit = false
                    }
                    .onAppear {
                        // Set initial zoom to fit when first shown
                        if !didSetInitialFit {
                            zoom = fitZoom
                            didSetInitialFit = true
                        }
                    }
                    .onChange(of: geo.size) { _ in
                        // If the user hasn't interacted, keep fitting on window resize
                        if !userAdjustedZoom {
                            zoom = computeFitZoom(container: geo.size, imageSize: image.size)
                        }
                    }
            }
            .scrollIndicators(.automatic)
        }
        .padding(contentInset)
        .toolbar {
            ToolbarItem(placement: .status) {
                Text(String(format: "%.0f%%", zoom * 100))
                    .monospacedDigit()
            }
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation { zoom = max(0.1, zoom / 1.25); userAdjustedZoom = true }
                    } label: { Image(systemName: "minus.magnifyingglass") }
                    Button {
                        withAnimation {
                            zoom = 1.0
                            userAdjustedZoom = true
                        }
                    } label: { Image(systemName: "dot.scope") }
                    Button {
                        withAnimation { zoom = min(8.0, zoom * 1.25); userAdjustedZoom = true }
                    } label: { Image(systemName: "plus.magnifyingglass") }
                }
            }
        }
    }

    private var magnificationGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let delta = value.magnification / lastScale
                lastScale = value.magnification
                zoom = min(8.0, max(0.1, zoom * delta))
            }
            .onEnded { _ in
                lastScale = 1.0
            }
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(width: lastDrag.width + value.translation.width, height: lastDrag.height + value.translation.height)
            }
            .onEnded { _ in
                lastDrag = offset
            }
    }
}

struct MetadataInspectorView: View {
    var selectedFile: URL?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let file = selectedFile {
                Text("Metadata for \(file.lastPathComponent)")
                    .font(.headline)
                Divider()
                Text("Camera: —")
                Text("Lens: —")
                Text("Shutter: —")
                Text("ISO: —")
                Text("GPS: —")
            } else {
                Text("No file selected")
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .frame(minWidth: 200)
    }
}
