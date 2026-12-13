from __future__ import annotations

import threading
import traceback
from PySide6.QtCore import QObject, Signal, Slot
from .media import VideoProcessor


class ProcessingWorker(QObject):
    progress = Signal(int)
    finished = Signal(str)
    failed = Signal(str)
    cancelled = Signal()

    def __init__(self, source: str, destination: str, mode: str, quality: str = "fast"):
        super().__init__()
        self.source, self.destination, self.mode, self.quality = source, destination, mode, quality
        self.stop_event = threading.Event()

    def cancel(self) -> None:
        self.stop_event.set()

    @Slot()
    def run(self) -> None:
        try:
            VideoProcessor().process(self.source, self.destination, self.mode,
                                      self.progress.emit, self.stop_event, self.quality)
            if self.stop_event.is_set():
                self.cancelled.emit()
            else:
                self.finished.emit(self.destination)
        except InterruptedError:
            self.cancelled.emit()
        except Exception as exc:
            self.failed.emit(f"{exc}\n\n{traceback.format_exc()}")
