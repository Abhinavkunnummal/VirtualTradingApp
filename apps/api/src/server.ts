import http from 'http';
import { Server as SocketIOServer } from 'socket.io';
import mongoose from 'mongoose';
import { createApp } from './app';
import { config, validateEnvironment } from './config';
import { SocketService } from './services/socket.service';
import { InstrumentMasterService } from './modules/market-data/instrumentMaster.service';
import { AngelOneService } from './modules/market-data/angelOne.service';
import { TickerBroadcastService } from './modules/market-data/tickerBroadcast.service';

async function bootstrap() {
  // Validate production configuration and missing environment variables
  validateEnvironment();

  const app = createApp();
  const server = http.createServer(app);

  // Initialize Socket.IO with centralized service
  const io = new SocketIOServer(server, {
    cors: { origin: config.corsOrigins, methods: ['GET', 'POST'] },
  });

  SocketService.init(io);

  // Attempt MongoDB connection if configured
  if (config.mongoUri) {
    try {
      await mongoose.connect(config.mongoUri, { serverSelectionTimeoutMS: 5000 });
      const isAtlas = config.mongoUri.includes('mongodb+srv') || config.mongoUri.includes('.mongodb.net');
      console.log(`Connected to MongoDB ${isAtlas ? 'Atlas (Cloud)' : 'Local'}`);
    } catch (err) {
      console.warn('MongoDB connection warning:', (err as Error).message);
      console.info('Tip: Verify IP address whitelist in MongoDB Atlas Network Access and MONGODB_URI credentials.');
    }
  }

  // The built-in catalog is ready synchronously; database seeding continues in the background so a
  // sleeping instance can answer its first request as early as possible
  InstrumentMasterService.init().catch((err: unknown) => {
    console.warn('Instrument master init warning:', (err as Error).message);
  });

  // Initialize Angel One connection on wake-up if credentials configured
  if (AngelOneService.isConfigured()) {
    AngelOneService.init().catch((err: unknown) => {
      console.warn('Angel One wake-up init warning:', (err as Error).message);
    });
  }

  // Push live prices for every watched symbol and match pending paper orders
  TickerBroadcastService.start();

  server.listen(config.port, () => {
    console.log(`TradeVerse AI API running on http://localhost:${config.port} (env: ${config.nodeEnv})`);
  });

  const shutdown = async (signal: string) => {
    console.log(`Received ${signal}. Initiating graceful shutdown...`);
    TickerBroadcastService.stop();
    server.close(async () => {
      console.log('HTTP and WebSocket server closed.');
      if (mongoose.connection.readyState !== 0) {
        await mongoose.connection.close();
        console.log('MongoDB connection closed.');
      }
      process.exit(0);
    });

    setTimeout(() => {
      console.error('Forced shutdown due to 10s timeout.');
      process.exit(1);
    }, 10000).unref();
  };

  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));
}

if (process.env.NODE_ENV !== 'test') {
  bootstrap();
}
