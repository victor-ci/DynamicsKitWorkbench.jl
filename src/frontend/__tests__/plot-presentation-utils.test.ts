import { describe, expect, it } from 'vitest';
import {
  applyPresentationToPlot,
  applyThemeToPlotLayout,
  clonePlotValue,
  defaultBranchLegendLabel,
  defaultBruteForceLegendLabel,
  normalizePlotExportSettings,
  normalizePlotPresentationSettings,
  parseLegendLabelOverrides,
  resolvePlotLabels,
} from '../plot-presentation-utils';

describe('plot-presentation-utils', () => {
  it('resolves label overrides while preserving auto defaults', () => {
    expect(resolvePlotLabels(
      {
        title: 'Henon bifurcation',
        x: 'Bifurcation parameter',
        y: 'State x1',
        z: 'State x2',
        colorbar: 'Period',
      },
      {
        showTitle: true,
        titleOverride: 'Figure 2',
        xOverride: 'r',
        yOverride: 'x_n',
        zOverride: '',
        colorbarOverride: 'Orbit period',
      },
    )).toEqual({
      title: 'Figure 2',
      x: 'r',
      y: 'x_n',
      z: 'State x2',
      colorbar: 'Orbit period',
    });
  });

  it('supports hiding the plot title without clearing axis labels', () => {
    expect(resolvePlotLabels(
      { title: 'Original title', x: 'x', y: 'y' },
      { showTitle: false, titleOverride: 'Ignored', xOverride: '', yOverride: '' },
    )).toEqual({
      title: '',
      x: 'x',
      y: 'y',
      z: '',
      colorbar: '',
    });
  });

  it('normalizes export settings into bounded paper-friendly values', () => {
    expect(normalizePlotExportSettings({
      format: 'pdf',
      theme: 'auto',
      width: '99999',
      height: '200',
      scale: '0.2',
    }, true)).toEqual({
      format: 'pdf',
      theme: 'light',
      width: 8000,
      height: 300,
      scale: 1,
    });
  });

  it('parses legend label overrides line-by-line', () => {
    expect(parseLegendLabelOverrides(`
      # comment
      Current · P1 · stable => Stable branch
      Brute force => Cloud
      invalid line
    `)).toEqual({
      'Current · P1 · stable': 'Stable branch',
      'Brute force': 'Cloud',
    });
  });

  it('clones Plotly values without JSON-coercing NaN or undefined', () => {
    const source = {
      x: [0, NaN, 2, Infinity],
      y: [1, 3, undefined, 4],
      marker: { color: undefined },
      meta: { separator: NaN },
    };
    const cloned = clonePlotValue(source);

    expect(cloned).not.toBe(source);
    expect(cloned.x).not.toBe(source.x);
    expect(Number.isNaN(cloned.x[1])).toBe(true);
    expect(cloned.x[3]).toBe(Infinity);
    expect(cloned.y[2]).toBeUndefined();
    expect(cloned.marker).toHaveProperty('color', undefined);
    expect(Number.isNaN(cloned.meta.separator)).toBe(true);
  });

  it('formats publication legend defaults without workbench-only wording', () => {
    expect(defaultBruteForceLegendLabel()).toBe('Brute-force sweep');
    expect(defaultBranchLegendLabel({
      layer: 'current',
      period: 2,
      stability: 'stable',
      colorBy: 'period',
      colorLabel: 'P2',
    })).toBe('P2 stable');
    expect(defaultBranchLegendLabel({
      layer: 'preview',
      period: 4,
      stability: 'unstable',
      colorBy: 'generation',
      colorLabel: 'generation 1',
    })).toBe('Preview P4 unstable · generation 1');
    expect(defaultBranchLegendLabel({
      layer: 'reference',
      period: 3,
      stability: 'stable',
      stabilityOnly: true,
    })).toBe('Stable branches');
    expect(defaultBranchLegendLabel({
      layer: 'current',
      period: 5,
      stability: 'unstable',
      stabilityOnly: true,
    })).toBe('Unstable branches');
  });

  it('normalizes typography and legend settings', () => {
    expect(normalizePlotPresentationSettings({
      fontFamily: 'Times New Roman, serif',
      titleFontSize: '22',
      axisTitleFontSize: '18',
      tickFontSize: '11',
      legendFontSize: '10',
      colorbarFontSize: '9',
      xTickFormat: '.3e',
      exponentFormat: 'power',
      showExponent: 'all',
      showLegend: false,
      legendTitle: 'Legend',
      stylePreset: 'paper_filled',
      legendLabelOverrides: 'A => B',
    })).toMatchObject({
      fontFamily: 'Times New Roman, serif',
      titleFontSize: 22,
      axisTitleFontSize: 18,
      tickFontSize: 11,
      legendFontSize: 10,
      colorbarFontSize: 9,
      xTickFormat: '.3e',
      exponentFormat: 'power',
      showExponent: 'all',
      showLegend: false,
      legendTitle: 'Legend',
      stylePreset: 'paper_filled',
      legendLabelOverrides: { A: 'B' },
    });
  });

  it('applies a readable light export theme to cartesian and 3d axes', () => {
    const themed = applyThemeToPlotLayout({
      paper_bgcolor: 'rgba(0,0,0,0)',
      plot_bgcolor: 'rgba(0,0,0,0)',
      font: { color: '#fff' },
      legend: { bgcolor: 'rgba(15,23,42,0.72)' },
      xaxis: { title: 'x', showspikes: true },
      yaxis2: { title: 'y2' },
      scene: {
        xaxis: { title: 'x' },
        yaxis: { title: 'y' },
        zaxis: { title: 'z', showspikes: true },
      },
    }, 'light');
    expect(themed.paper_bgcolor).toBe('#ffffff');
    expect(themed.plot_bgcolor).toBe('#ffffff');
    expect((themed.font as Record<string, unknown>).color).toBe('#0f172a');
    expect((themed.xaxis as Record<string, unknown>).gridcolor).toBe('rgba(15, 23, 42, 0.12)');
    expect((themed.xaxis as Record<string, unknown>).spikecolor).toBe('rgba(15, 23, 42, 0.5)');
    expect((((themed.scene as Record<string, unknown>).zaxis as Record<string, unknown>).gridcolor)).toBe('rgba(15, 23, 42, 0.12)');
  });

  it('applies typography, legend relabeling, and grayscale styling to a plot', () => {
    const { traces, layout } = applyPresentationToPlot([
      {
        type: 'scattergl',
        name: 'Current · P1 · stable',
        showlegend: true,
        legendgroup: 'branch-a',
        line: { color: '#60a5fa' },
        marker: { color: '#60a5fa', symbol: 'circle' },
      },
      {
        type: 'heatmap',
        name: 'Period map',
        showlegend: false,
        colorscale: [[0, '#0000ff'], [1, '#ff0000']],
        colorbar: { title: 'Period' },
      },
    ], {
      title: { text: 'Original title' },
      xaxis: { title: 'x' },
      yaxis: { title: 'y' },
      legend: {},
    }, normalizePlotPresentationSettings({
      fontFamily: 'Times New Roman, serif',
      legendTitle: 'Figure legend',
      legendLabelOverrides: 'Current · P1 · stable => Stable branch',
      stylePreset: 'paper_grayscale',
      showLegend: true,
      xTickFormat: '.2e',
      exponentFormat: 'power',
      showExponent: 'all',
    }));

    const branchTrace = traces[0] as Record<string, unknown>;
    const heatmapTrace = traces[1] as Record<string, unknown>;
    expect(branchTrace.name).toBe('Stable branch');
    expect((branchTrace.line as Record<string, unknown>).dash).toBe('solid');
    expect((branchTrace.marker as Record<string, unknown>).symbol).toBe('circle');
    expect(heatmapTrace.colorscale).toEqual([
      [0, '#111827'],
      [0.2, '#374151'],
      [0.4, '#6b7280'],
      [0.7, '#9ca3af'],
      [1, '#f3f4f6'],
    ]);
    expect(((layout.legend as Record<string, unknown>).title as Record<string, unknown>).text).toBe('Figure legend');
    expect((((layout.xaxis as Record<string, unknown>).title as Record<string, unknown>).font as Record<string, unknown>).family).toBe('Times New Roman, serif');
    expect((layout.xaxis as Record<string, unknown>).tickformat).toBe('.2e');
    expect((layout.xaxis as Record<string, unknown>).exponentformat).toBe('power');
  });

  it('applies filled-paper styling to categorical and lyapunov heatmaps', () => {
    const { traces } = applyPresentationToPlot([
      {
        type: 'heatmap',
        name: 'Period map',
        colorscale: [[0, '#000'], [1, '#fff']],
        zmax: 4.5,
        colorbar: { title: 'Period', ticktext: ['0 / chaotic', '1', '2', '3', '4'] },
        meta: { paperFilledRole: 'period' },
      },
      {
        type: 'heatmap',
        name: 'Lyapunov map',
        colorscale: 'RdBu',
        zmin: -1,
        zmax: 1,
        zmid: 0,
        colorbar: { title: 'Largest Lyapunov exponent' },
        meta: { paperFilledRole: 'lyapunov' },
      },
      {
        type: 'contour',
        name: 'Boundaries',
        line: { color: '#aaa', width: 0.5 },
        meta: { paperFilledRole: 'period-boundaries' },
      },
    ], {
      title: { text: 'Filled paper' },
      xaxis: { title: 'x' },
      yaxis: { title: 'y' },
    }, normalizePlotPresentationSettings({
      stylePreset: 'paper_filled',
      showLegend: true,
    }));

    const periodTrace = traces[0] as Record<string, unknown>;
    const lyapunovTrace = traces[1] as Record<string, unknown>;
    const boundaryTrace = traces[2] as Record<string, unknown>;
    expect(Array.isArray(periodTrace.colorscale)).toBe(true);
    expect((periodTrace.colorscale as unknown[]).slice(0, 4)).toEqual([
      [0, '#ffffff'],
      [0.2, '#ffffff'],
      [0.2, '#fff3b0'],
      [0.4, '#fff3b0'],
    ]);
    expect(((periodTrace.colorbar as Record<string, unknown>).ticktext as unknown[])).toEqual([
      '0 / chaotic', 'P1', 'P2', 'P3', 'P4',
    ]);
    expect(lyapunovTrace.colorscale).toEqual([
      [0.0, '#12355b'],
      [0.16, '#2f6690'],
      [0.32, '#6fa3c8'],
      [0.48, '#d9e7f5'],
      [0.5, '#ffffff'],
      [0.52, '#fff3e6'],
      [0.68, '#f7b267'],
      [0.84, '#f4845f'],
      [1.0, '#d1495b'],
    ]);
    expect((boundaryTrace.line as Record<string, unknown>).color).toBe('#111827');
    expect((boundaryTrace.line as Record<string, unknown>).width).toBe(1.15);
    expect('_paperFilledRole' in periodTrace).toBe(false);
  });

  it('reuses bulk heatmap arrays while cloning mutable presentation wrappers', () => {
    const x = [0, 1, 2];
    const y = [0, 1];
    const z = [[0, 1, 2], [2, 3, 4]];
    const sourceTrace = {
      type: 'heatmap',
      name: 'Large map',
      x,
      y,
      z,
      colorscale: [[0, '#000'], [1, '#fff']],
      colorbar: { title: 'Period' },
      meta: { paperFilledRole: 'period' },
    };

    const { traces } = applyPresentationToPlot([sourceTrace], {
      title: { text: 'Heatmap' },
      xaxis: { title: 'x' },
      yaxis: { title: 'y' },
    }, normalizePlotPresentationSettings({
      stylePreset: 'paper_filled',
      showLegend: true,
    }));

    const renderedTrace = traces[0] as Record<string, unknown>;
    expect(renderedTrace).not.toBe(sourceTrace);
    expect(renderedTrace.x).toBe(x);
    expect(renderedTrace.y).toBe(y);
    expect(renderedTrace.z).toBe(z);
    expect(renderedTrace.colorscale).not.toBe(sourceTrace.colorscale);
    expect(renderedTrace.colorbar).not.toBe(sourceTrace.colorbar);
    expect(sourceTrace.colorscale).toEqual([[0, '#000'], [1, '#fff']]);
  });

  it('clones nested axis title fonts before typography updates', () => {
    const layout = {
      title: { text: 'Figure' },
      xaxis: { title: { text: 'x', font: { family: 'Original', size: 10 } } },
      yaxis: { title: { text: 'y', font: { family: 'Original', size: 10 } } },
    };

    const { layout: renderedLayout } = applyPresentationToPlot([], layout, normalizePlotPresentationSettings({
      fontFamily: 'Times New Roman, serif',
      axisTitleFontSize: 18,
      showLegend: true,
    }));

    expect((((renderedLayout.xaxis as Record<string, unknown>).title as Record<string, unknown>).font as Record<string, unknown>).family).toBe('Times New Roman, serif');
    expect((((layout.xaxis as Record<string, unknown>).title as Record<string, unknown>).font as Record<string, unknown>).family).toBe('Original');
  });

  it('keeps paper-filled zero-only categorical maps in the zero class', () => {
    const { traces } = applyPresentationToPlot([
      {
        type: 'heatmap',
        name: 'Zero-only map',
        colorscale: [[0, '#000'], [1, '#fff']],
        zmax: 0.5,
        colorbar: { title: 'Period', ticktext: ['0 / chaotic'] },
        meta: { paperFilledRole: 'period' },
      },
    ], {
      title: { text: 'Zero-only' },
      xaxis: { title: 'x' },
      yaxis: { title: 'y' },
    }, normalizePlotPresentationSettings({
      stylePreset: 'paper_filled',
      showLegend: true,
    }));

    const periodTrace = traces[0] as Record<string, unknown>;
    expect(periodTrace.colorscale).toEqual([
      [0, '#ffffff'],
      [1, '#ffffff'],
    ]);
  });
});
