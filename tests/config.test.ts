import { describe, expect, it } from 'vitest';
import { loadConfig } from '../src/config';

describe('loadConfig', () => {
  it('returns safe defaults when environment variables are unset', () => {
    const config = loadConfig({});

    expect(config).toEqual({
      port: 8080,
      logLevel: 'info',
      appEnv: 'development',
      appVersion: '1.0.0',
    });
  });

  it('parses valid environment variables', () => {
    const config = loadConfig({
      PORT: '3000',
      LOG_LEVEL: 'DEBUG',
      APP_ENV: 'production',
      APP_VERSION: '2.1.0',
    });

    expect(config).toEqual({
      port: 3000,
      logLevel: 'debug',
      appEnv: 'production',
      appVersion: '2.1.0',
    });
  });

  it('throws on invalid PORT values', () => {
    expect(() => loadConfig({ PORT: 'abc' })).toThrow(/Invalid PORT/);
    expect(() => loadConfig({ PORT: '0' })).toThrow(/Invalid PORT/);
    expect(() => loadConfig({ PORT: '70000' })).toThrow(/Invalid PORT/);
  });

  it('throws on invalid LOG_LEVEL values', () => {
    expect(() => loadConfig({ LOG_LEVEL: 'verbose' })).toThrow(/Invalid LOG_LEVEL/);
  });
});
