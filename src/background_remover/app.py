from __future__ import annotations

import sys
from pathlib import Path

from PySide6.QtCore import Qt, QThread
from PySide6.QtWidgets import (
    QApplication, QFileDialog, QFrame, QHBoxLayout, QLabel, QMainWindow,
    QMessageBox, QProgressBar, QPushButton, QComboBox, QVBoxLayout, QWidget,
)

from .media import probe_video
from .worker import ProcessingWorker


STYLE = """
QWidget { background: #111018; color: #eeeaf5; font-family: Arial; font-size: 13px; }
QMainWindow { background: #0d0b12; }
QFrame#panel { background: #191622; border: 1px solid #342b43; border-radius: 12px; }
QLabel#brand { color: #f4efff; font-size: 25px; font-weight: 800; letter-spacing: 3px; }
QLabel#muted { color: #a49bad; }
QPushButton { background: #30263d; border: 1px solid #5b4770; border-radius: 8px; padding: 11px 16px; color: #fff; }
QPushButton:hover { background: #463356; border-color: #a77bca; }
QPushButton:disabled { color: #766e7d; background: #211d28; border-color: #302b36; }
QPushButton#primary { background: #74449a; border-color: #a879ce; font-weight: 700; }
QComboBox { background: #211c2a; border: 1px solid #4c3c5d; border-radius: 7px; padding: 9px; min-width: 190px; }
QProgressBar { background: #211d29; border: 1px solid #40334e; border-radius: 6px; height: 13px; text-align: center; }
QProgressBar::chunk { background: #9a64c2; border-radius: 5px; }
"""


class MainWindow(QMainWindow):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("NOCTURNE — Background Remover")
        self.resize(1080, 700)
        self.source: str | None = None
        self.worker: ProcessingWorker | None = None
        self.thread: QThread | None = None

        root = QWidget()
        layout = QVBoxLayout(root)
        layout.setContentsMargins(30, 24, 30, 26)
        layout.setSpacing(18)

        header = QHBoxLayout()
        brand = QLabel("NOCTURNE")
        brand.setObjectName("brand")
        header.addWidget(brand)
        header.addStretch()
        tagline = QLabel("VIDEO BACKGROUND STUDIO")
        tagline.setObjectName("muted")
        header.addWidget(tagline)
        layout.addLayout(header)

        intro = QLabel("Remove the background. Keep the subject.")
        intro.setStyleSheet("font-size: 22px; font-weight: 650;")
        layout.addWidget(intro)
        subtitle = QLabel("Private, local video processing — designed for Intel-powered Macs.")
        subtitle.setObjectName("muted")
        layout.addWidget(subtitle)

        panels = QHBoxLayout()
        panels.setSpacing(16)
        panels.addWidget(self._panel("01  SOURCE VIDEO", "Choose a video to begin."), 1)
        panels.addWidget(self._panel("02  OUTPUT", "Choose how the finished video should look."), 1)
        layout.addLayout(panels, 1)

        actions = QHBoxLayout()
        self.status = QLabel("Ready")
        self.status.setObjectName("muted")
        actions.addWidget(self.status)
        actions.addStretch()
        self.cancel_button = QPushButton("Cancel")
        self.cancel_button.setEnabled(False)
        self.cancel_button.clicked.connect(self.cancel_processing)
        actions.addWidget(self.cancel_button)
        self.process_button = QPushButton("REMOVE BACKGROUND")
        self.process_button.setObjectName("primary")
        self.process_button.setEnabled(False)
        self.process_button.clicked.connect(self.start_processing)
        actions.addWidget(self.process_button)
        layout.addLayout(actions)

        self.progress = QProgressBar()
        self.progress.setRange(0, 100)
        self.progress.setValue(0)
        layout.addWidget(self.progress)

        footer = QLabel("LOCAL PROCESSING  •  FRAME-STREAMED PIPELINE  •  INTEL MAC SUPPORT")
        footer.setObjectName("muted")
        footer.setAlignment(Qt.AlignmentFlag.AlignCenter)
        layout.addWidget(footer)
        self.setCentralWidget(root)

    def _panel(self, title: str, description: str) -> QFrame:
        panel = QFrame()
        panel.setObjectName("panel")
        box = QVBoxLayout(panel)
        box.setContentsMargins(22, 20, 22, 22)
        box.setSpacing(14)
        heading = QLabel(title)
        heading.setStyleSheet("font-weight: 700; color: #cba9e8; letter-spacing: 1px;")
        box.addWidget(heading)
        detail = QLabel(description)
        detail.setObjectName("muted")
        detail.setWordWrap(True)
        box.addWidget(detail)
        if title.startswith("01"):
            self.file_label = QLabel("No video selected")
            self.file_label.setWordWrap(True)
            self.file_label.setStyleSheet("font-size: 16px; font-weight: 600;")
            box.addWidget(self.file_label)
            self.metadata_label = QLabel("MP4, MOV and other FFmpeg-supported formats")
            self.metadata_label.setObjectName("muted")
            box.addWidget(self.metadata_label)
            box.addStretch()
            choose = QPushButton("CHOOSE VIDEO")
            choose.clicked.connect(self.choose_video)
            box.addWidget(choose)
        else:
            self.mode = QComboBox()
            self.mode.addItem("Transparent background (ProRes 4444)", "transparent")
            self.mode.addItem("Blur original background", "blur")
            box.addWidget(QLabel("BACKGROUND TREATMENT"))
            box.addWidget(self.mode)
            self.quality = QComboBox()
            self.quality.addItem("Fast — 720p AI processing", "fast")
            self.quality.addItem("Balanced — 1080p AI processing", "balanced")
            self.quality.addItem("Maximum detail — original resolution", "detail")
            box.addWidget(QLabel("PROCESSING SPEED"))
            box.addWidget(self.quality)
            hint = QLabel("Fast mode reduces AI workload by processing at up to 720p, then restores the result to the original video size. Choose Maximum detail when fine hair or intricate edges matter most.")
            hint.setObjectName("muted")
            hint.setWordWrap(True)
            box.addWidget(hint)
            box.addStretch()
            self.output_label = QLabel("Output is saved beside your source video.")
            self.output_label.setObjectName("muted")
            self.output_label.setWordWrap(True)
            box.addWidget(self.output_label)
        return panel

    def choose_video(self) -> None:
        path, _ = QFileDialog.getOpenFileName(
            self, "Choose source video", str(Path.home()),
            "Video files (*.mp4 *.mov *.m4v *.mkv *.avi *.webm);;All files (*)",
        )
        if not path:
            return
        try:
            info = probe_video(path)
        except Exception as exc:
            QMessageBox.critical(self, "Cannot open video", str(exc))
            return
        self.source = path
        self.file_label.setText(Path(path).name)
        self.metadata_label.setText(
            f"{info.width} × {info.height}   •   {info.fps:.2f} fps   •   {info.duration / 60:.1f} min"
        )
        self.process_button.setEnabled(True)
        self.status.setText("Source video ready")

    def start_processing(self) -> None:
        if not self.source:
            return
        suffix = ".mov" if self.mode.currentData() == "transparent" else ".mp4"
        default = str(Path(self.source).with_name(f"{Path(self.source).stem}_NOCTURNE{suffix}"))
        destination, _ = QFileDialog.getSaveFileName(
            self, "Save processed video", default,
            "QuickTime Movie (*.mov)" if suffix == ".mov" else "MP4 Video (*.mp4)",
        )
        if not destination:
            return
        if not destination.lower().endswith(suffix):
            destination += suffix
        self.set_busy(True)
        self.progress.setValue(0)
        self.status.setText("Loading the temporal video model…")
        self.thread = QThread(self)
        self.worker = ProcessingWorker(
            self.source, destination, self.mode.currentData(), self.quality.currentData()
        )
        self.worker.moveToThread(self.thread)
        self.thread.started.connect(self.worker.run)
        self.worker.progress.connect(self.progress.setValue)
        self.worker.finished.connect(self.processing_finished)
        self.worker.failed.connect(self.processing_failed)
        self.worker.cancelled.connect(self.processing_cancelled)
        self.worker.finished.connect(self.thread.quit)
        self.worker.failed.connect(self.thread.quit)
        self.worker.cancelled.connect(self.thread.quit)
        self.thread.finished.connect(self.thread.deleteLater)
        self.thread.start()

    def cancel_processing(self) -> None:
        if self.worker:
            self.worker.cancel()
            self.status.setText("Cancelling…")

    def set_busy(self, busy: bool) -> None:
        self.process_button.setEnabled(not busy and self.source is not None)
        self.cancel_button.setEnabled(busy)

    def processing_finished(self, path: str) -> None:
        self.set_busy(False)
        self.status.setText("Finished — video exported")
        QMessageBox.information(self, "Export complete", f"Your video is ready:\n{path}")

    def processing_failed(self, error: str) -> None:
        self.set_busy(False)
        self.status.setText("Processing failed")
        QMessageBox.critical(self, "Processing error", error[-5000:])

    def processing_cancelled(self) -> None:
        self.set_busy(False)
        self.status.setText("Processing cancelled")


def main() -> int:
    app = QApplication(sys.argv)
    app.setApplicationName("NOCTURNE Background Remover")
    app.setStyleSheet(STYLE)
    window = MainWindow()
    window.show()
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
