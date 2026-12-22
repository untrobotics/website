'use strict';

const { SlashCommandBuilder, MessageFlags } = require('discord.js');

module.exports = {
  data: new SlashCommandBuilder()
    .setName('ping')
    .setDescription('Check that the bot is alive and see its latency.'),

  async execute(interaction) {
    const sent = await interaction.reply({
      content: 'Pinging…',
      flags: MessageFlags.Ephemeral,
      fetchReply: true,
    });
    const roundtrip = sent.createdTimestamp - interaction.createdTimestamp;
    const ws = Math.round(interaction.client.ws.ping);
    await interaction.editReply(
      `Pong! Roundtrip **${roundtrip}ms**, gateway **${ws}ms**.`
    );
  },
};
