import dotenv from 'dotenv';
import { z } from 'zod';

dotenv.config();

const envSchema = z.object({
  PORT: z.string().default('5000').transform((v) => parseInt(v, 10)),
  NODE_ENV: z.enum(['development', 'production', 'test']).default('development'),
  MONGODB_URI: z.string().default('mongodb://127.0.0.1:27017/tradeverse'),
  JWT_ACCESS_SECRET: z.string().min(32, 'JWT_ACCESS_SECRET must be at least 32 characters long').default('tradeverse_dev_jwt_access_secret_key_32_chars_minimum!'),
  JWT_REFRESH_SECRET: z.string().min(32, 'JWT_REFRESH_SECRET must be at least 32 characters long').default('tradeverse_dev_jwt_refresh_secret_key_32_chars_minimum!'),
  CORS_ORIGINS: z.string().default('*'),
  STARTING_CAPITAL: z.string().default('0').transform((v) => parseFloat(v)),
  ALPHA_VANTAGE_API_KEY: z.string().optional().default(''),
  ALPHA_VANTAGE_RPM: z.coerce.number().int().min(1).default(5),
  ALPHA_VANTAGE_RPD: z.coerce.number().int().min(1).default(25),
  FINNHUB_API_KEY: z.string().optional().default(''),
  TWELVE_DATA_API_KEY: z.string().optional().default(''),
  BINANCE_WS_URL: z.string().default('wss://data-stream.binance.vision/ws'),
  ANGEL_ONE_API_KEY: z.string().optional().default(''),
  ANGEL_ONE_CLIENT_CODE: z.string().optional().default(''),
  ANGEL_ONE_PIN: z.string().optional().default(''),
  ANGEL_ONE_TOTP_SECRET: z.string().optional().default(''),
});

const parsedEnv = envSchema.safeParse(process.env);

if (!parsedEnv.success) {
  console.error('[Config Error] Invalid environment configuration:');
  parsedEnv.error.issues.forEach((issue) => {
    console.error(` - ${issue.path.join('.')}: ${issue.message}`);
  });
  if (process.env.NODE_ENV === 'production') {
    throw new Error('Fatal: Invalid production environment configuration');
  }
}

const env = parsedEnv.success ? parsedEnv.data : envSchema.parse({});

export const config = {
  port: env.PORT,
  nodeEnv: env.NODE_ENV,
  mongoUri: env.MONGODB_URI,
  jwtAccessSecret: env.JWT_ACCESS_SECRET,
  jwtRefreshSecret: env.JWT_REFRESH_SECRET,
  corsOrigins: env.CORS_ORIGINS,
  startingCapital: env.STARTING_CAPITAL,
  alphaVantageApiKey: env.ALPHA_VANTAGE_API_KEY,
  alphaVantageRpm: env.ALPHA_VANTAGE_RPM,
  alphaVantageRpd: env.ALPHA_VANTAGE_RPD,
  finnhubApiKey: env.FINNHUB_API_KEY,
  twelveDataApiKey: env.TWELVE_DATA_API_KEY,
  binanceWsUrl: env.BINANCE_WS_URL,
  binanceWsFallbackUrl: env.BINANCE_WS_URL.includes('binance.vision')
    ? 'wss://stream.binance.com:9443/ws'
    : 'wss://data-stream.binance.vision/ws',
  angelOneApiKey: env.ANGEL_ONE_API_KEY,
  angelOneClientCode: env.ANGEL_ONE_CLIENT_CODE,
  angelOnePin: env.ANGEL_ONE_PIN,
  angelOneTotpSecret: env.ANGEL_ONE_TOTP_SECRET,
  isProduction: env.NODE_ENV === 'production',
  isTest: env.NODE_ENV === 'test',
};

export function validateEnvironment(): { isValid: boolean; missing: string[]; warnings: string[] } {
  const missing: string[] = [];
  const warnings: string[] = [];

  if (process.env.NODE_ENV === 'production') {
    if (!process.env.MONGODB_URI) missing.push('MONGODB_URI');
    if (!process.env.JWT_ACCESS_SECRET) missing.push('JWT_ACCESS_SECRET');
    if (!process.env.JWT_REFRESH_SECRET) missing.push('JWT_REFRESH_SECRET');
  }

  if (!process.env.ANGEL_ONE_API_KEY || !process.env.ANGEL_ONE_CLIENT_CODE) {
    warnings.push('ANGEL_ONE_API_KEY / CLIENT_CODE (Realtime Indian market feed falling back to delayed quotes)');
  }
  if (!process.env.FINNHUB_API_KEY) {
    warnings.push('FINNHUB_API_KEY (US stock trades will show Delayed badge)');
  }

  if (missing.length > 0) {
    console.error(`[Fatal Config Error] Missing required production environment variables: ${missing.join(', ')} (secret values are never printed)`);
    if (process.env.NODE_ENV === 'production') {
      throw new Error(`Fatal: Missing required environment variables: ${missing.join(', ')}`);
    }
  }

  if (warnings.length > 0 && process.env.NODE_ENV !== 'test') {
    console.warn(`[Config Notice] Optional provider environment variables not configured: ${warnings.join('; ')}`);
  }

  return { isValid: missing.length === 0, missing, warnings };
}
