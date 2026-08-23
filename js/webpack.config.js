const path = require('path');
const TerserPlugin = require('terser-webpack-plugin');

module.exports = {
    mode: "production",
    entry: "./src/main.ts",
    output: {
        path: path.resolve(__dirname, "dist"),
        filename: "gotty-bundle.js"
    },
    devtool: "hidden-source-map",
    resolve: {
        extensions: [".ts", ".tsx", ".js"],
    },
    module: {
        rules: [
            {
                test: /\.tsx?$/,
                loader: "ts-loader",
                exclude: /node_modules/
            }
        ]
    },
    performance: {
        hints: false
    },
    optimization: {
        minimizer: [
            // Keep third party license comments inside the single bundle
            // instead of splitting them into a separate .LICENSE.txt file.
            new TerserPlugin({ extractComments: false })
        ]
    }
};
