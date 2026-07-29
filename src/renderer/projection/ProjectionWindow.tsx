import React, { useRef, useEffect, useState } from 'react';
import { AnimationRenderer } from './AnimationRenderer';
import {
  LyricLine,
  LyricsStyle,
  PeerMessageType,
  defaultStyle,
} from '../../shared/types';
import { calculateLineProgress, getNearestLineIndex } from '../models/LyricsModels';

interface ProjectionState {
  lyrics: LyricLine[];
  currentLineIndex: number;
  lineProgress: number;
  isPlaying: boolean;
  style: LyricsStyle;
}

const ProjectionWindow: React.FC = () => {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const rendererRef = useRef<AnimationRenderer | null>(null);
  const [state, setState] = useState<ProjectionState>({
    lyrics: [],
    currentLineIndex: -1,
    lineProgress: 0,
    isPlaying: false,
    style: defaultStyle,
  });

  // Initialize renderer and set up canvas
  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;

    const renderer = new AnimationRenderer(canvas, state.style);
    rendererRef.current = renderer;

    // Resize canvas to fill window
    const resizeCanvas = () => {
      renderer.resize(window.innerWidth, window.innerHeight);
    };

    resizeCanvas();
    window.addEventListener('resize', resizeCanvas);

    // Start animation loop (AnimationRenderer has its own internal loop)
    renderer.start();

    return () => {
      window.removeEventListener('resize', resizeCanvas);
      renderer.destroy();
    };
  }, []);

  // Update renderer when state changes
  useEffect(() => {
    if (rendererRef.current) {
      rendererRef.current.setState(
        state.lyrics,
        state.currentLineIndex,
        state.lineProgress,
        state.isPlaying
      );
    }
  }, [state.lyrics, state.currentLineIndex, state.lineProgress, state.isPlaying]);

  // Update style
  useEffect(() => {
    if (rendererRef.current) {
      rendererRef.current.setStyle(state.style);
    }
  }, [state.style]);

  // Subscribe to peer messages from main process
  useEffect(() => {
    if (!window.electronAPI) {
      console.warn('electronAPI not available in projection window');
      return;
    }

    // Handle peer messages
    const unsubscribePeer = window.electronAPI.onPeerMessage((message: any) => {
      switch (message.type) {
        case PeerMessageType.SongLoaded:
          if (message.payload) {
            setState((prev) => ({
              ...prev,
              lyrics: message.payload.lyrics || [],
              currentLineIndex: -1,
              lineProgress: 0,
            }));
          }
          break;

        case PeerMessageType.PlaybackSync:
          if (message.payload) {
            setState((prev) => {
              const currentTime = Number(message.payload.currentTime ?? 0);
              const currentLineIndex = getNearestLineIndex(prev.lyrics, currentTime);
              const currentLine = currentLineIndex >= 0 ? prev.lyrics[currentLineIndex] : null;
              const nextLine = currentLineIndex >= 0 ? prev.lyrics[currentLineIndex + 1] ?? null : null;
              const suppliedProgress = Number(message.payload.lineProgress);
              const lineProgress = Number.isFinite(suppliedProgress)
                ? Math.max(0, Math.min(1, suppliedProgress))
                : calculateLineProgress(currentTime, currentLine, nextLine);
              return {
                ...prev,
                currentLineIndex,
                lineProgress,
                isPlaying: message.payload.isPlaying ?? prev.isPlaying,
              };
            });
          }
          break;

        case PeerMessageType.LineChanged:
          if (message.payload) {
            setState((prev) => ({
              ...prev,
              currentLineIndex: message.payload.lineIndex ?? prev.currentLineIndex,
              lineProgress: message.payload.lineProgress ?? prev.lineProgress,
            }));
          }
          break;

        default:
          break;
      }
    });

    // Handle style updates (from main window)
    const unsubscribeStyle = window.electronAPI.onStyleUpdated((style: LyricsStyle) => {
        setState((prev) => ({
          ...prev,
          style,
        }));
      });

    return () => {
      unsubscribePeer();
      unsubscribeStyle();
    };
  }, []);

  return (
    <canvas
      ref={canvasRef}
      style={{
        width: '100%',
        height: '100%',
        display: 'block',
        backgroundColor: '#000000',
      }}
    />
  );
};

export default ProjectionWindow;
