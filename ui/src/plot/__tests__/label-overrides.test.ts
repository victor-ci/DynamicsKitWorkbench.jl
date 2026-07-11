import { describe, expect, it } from 'vitest';
import { applyLabelOverrides } from '../build-figure';

describe('applyLabelOverrides', () => {
  const overrides = {
    sessionId: 's-1',
    title: 'Custom title',
    xTitle: 'Drive a',
    yTitle: 'x (section)',
    x2Title: 'f (Hz)',
    zTitle: 'x3',
  };

  it('applies axis text only for the matching session', () => {
    const layout: Record<string, unknown> = { xaxis: {}, yaxis: {}, xaxis2: {} };
    applyLabelOverrides(layout, overrides, 's-1');
    expect((layout.xaxis as { title: { text: string } }).title.text).toBe('Drive a');
    expect((layout.yaxis as { title: { text: string } }).title.text).toBe('x (section)');
    expect((layout.xaxis2 as { title: { text: string } }).title.text).toBe('f (Hz)');

    const stale: Record<string, unknown> = { xaxis: { title: { text: 'a' } } };
    applyLabelOverrides(stale, overrides, 'other-session');
    expect((stale.xaxis as { title: { text: string } }).title.text).toBe('a');
  });

  it('routes x/y/z onto the 3D scene when one exists', () => {
    const layout: Record<string, unknown> = { scene: { xaxis: {}, yaxis: {}, zaxis: {} }, xaxis: {} };
    applyLabelOverrides(layout, overrides, 's-1');
    const scene = layout.scene as Record<string, { title?: { text: string } }>;
    expect(scene.xaxis.title?.text).toBe('Drive a');
    expect(scene.zaxis.title?.text).toBe('x3');
    // The flat xaxis is left alone when a scene owns the axes.
    expect((layout.xaxis as { title?: unknown }).title).toBeUndefined();
  });

  it('leaves fields without overrides untouched and tolerates null', () => {
    const layout: Record<string, unknown> = { xaxis: { title: { text: 'a' } }, yaxis: {} };
    applyLabelOverrides(layout, { sessionId: 's-1', yTitle: 'y!' }, 's-1');
    expect((layout.xaxis as { title: { text: string } }).title.text).toBe('a');
    expect((layout.yaxis as { title: { text: string } }).title.text).toBe('y!');
    applyLabelOverrides(layout, null, 's-1'); // no-op
    expect((layout.yaxis as { title: { text: string } }).title.text).toBe('y!');
  });
});
